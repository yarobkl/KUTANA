"""Private, bounded, in-memory metrics contract for the Development fixture only."""
from __future__ import annotations

from dataclasses import dataclass, field
import secrets
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from broker import VerifiedListing


# No synthetic state is extrapolated to live CloudKit; real completeness needs an
# authenticated server receipt ledger. The immutable set here is test configuration.
@dataclass(frozen=True)
class MetricsSource:
    jobs: dict[str, VerifiedListing] = field(default_factory=dict)
    complete_receipt_jobs: frozenset[str] = frozenset()


class MetricsMixin:
    """Call dispatch_metrics before common dispatch when the path is a metrics route."""

    def configure_metrics(self, source=None):
        from broker import require

        with self._lock:
            self._active()
            require(not hasattr(self, "_metrics_source"), 409, "metrics_already_configured")
            require(source is None or type(source) is MetricsSource)
            self._metrics_source = MetricsSource(dict(source.jobs), frozenset(source.complete_receipt_jobs)) \
                if source else MetricsSource()
            self._metric_proofs, self._metric_views = {}, {}
            self._metric_favorite_states, self._metric_favorite_operations = {}, {}

    def mint_detail_open_proof(self, *, kind, publication, account, opening, visible, foreground, route):
        """Test harness only. Never expose as an HTTP route or use for attestation."""
        from broker import require, token_digest, uuid_string

        with self._lock:
            now = self._active()
            require(hasattr(self, "_metrics_source"), 503, "metrics_fixture_disabled")
            self._metric_proofs = {k: v for k, v in self._metric_proofs.items() if v[-1] > now}
            require(len(self._metric_proofs) < 256, 429, "fixture_limit")
            self._metric_listing(kind, publication)
            require(type(account) is str and account in self._cloud_to_apple, 403, "unknown_fixture_account")
            require(type(visible) is bool and type(foreground) is bool and route in ("detail", "list", "own", "thread"))
            token = secrets.token_urlsafe(24)
            self._metric_proofs[token_digest(token)] = (
                kind, publication, account, uuid_string(opening), visible, foreground, route, now + 30
            )
            return token

    def _metric_listing(self, kind, publication):
        from broker import VerifiedListing, require, uuid_string

        require(kind in ("sale", "job"), 404, "publication_not_available")
        records = self.cloud.listings if kind == "sale" else self._metrics_source.jobs
        record = records.get(uuid_string(publication))
        require(type(record) is VerifiedListing and record.active is True, 404, "publication_not_available")
        return record

    def _metric_aggregate(self, context):
        return {
            "views": sum(key[:2] == context for key in self._metric_views),
            "favorites": sum(key[:2] == context and state[0] for key, state in self._metric_favorite_states.items()),
        }

    def dispatch_metrics(self, method, path, body, bearer=None):
        from broker import Rejection, fields, require, token_digest, uuid_string

        with self._lock:
            now = self._active()
            require(hasattr(self, "_metrics_source"), 503, "metrics_fixture_disabled")
            parts = path.split("/")
            require(len(parts) in (5, 6) and parts[:3] == ["", "v1", "metrics"], 404, "unknown_route")
            kind, publication = parts[3:5]
            context = (kind, publication)
            action = parts[5] if len(parts) == 6 else None
            if method == "GET":
                fields(body)
            if method == "GET" and action is None:
                self._metric_listing(*context)
                return 200, self._metric_aggregate(context)

            self._prune(now)
            account, _ = self._session(bearer, now)
            listing = self._metric_listing(*context)
            actor = (*context, account)
            if method == "GET" and action == "owner":
                require(account == listing.creator, 404, "owner_metrics_not_found")
                aggregate = self._metric_aggregate(context)
                if kind == "job":
                    require(publication in self._metrics_source.complete_receipt_jobs,
                            503, "application_receipts_unavailable")
                    aggregate["confirmed_applications"] = sum(
                        entry.job_id == publication and entry.confirmed is True
                        and entry.recruiter == listing.creator and entry.applicant != listing.creator
                        for entry in self.cloud.applications.values()
                    )
                return 200, aggregate

            if action == "views" and method == "POST":
                fields(body, "opening", "fixture_detail_proof")
                require(account != listing.creator, 403, "self_view")
                view = (*actor, uuid_string(body["opening"]))
                digest = token_digest(body["fixture_detail_proof"])
                if view in self._metric_views:
                    require(self._metric_views[view] == digest, 409, "conflicting_retry")
                    return 200, {"recorded": False}
                proof = self._metric_proofs.get(digest)
                require(proof is not None and proof[:4] == view and proof[4:7] == (True, True, "detail")
                        and proof[-1] > now, 403, "invalid_detail_fixture")
                require(len(self._metric_views) < 1024, 429, "fixture_limit")
                del self._metric_proofs[digest]
                self._metric_views[view] = digest
                return 201, {"recorded": True}

            if action == "favorite" and method in ("GET", "POST"):
                require(account != listing.creator, 403, "self_favorite")
                active, revision = self._metric_favorite_states.get(actor, (False, 0))
                if method == "GET":
                    return 200, {"active": active, "revision": revision}
                fields(body, "operation", "active", "revision")
                require(type(body["active"]) is bool and type(body["revision"]) is int and body["revision"] >= 0)
                operation = (*actor, uuid_string(body["operation"]))
                requested = (body["active"], body["revision"])
                if operation in self._metric_favorite_operations:
                    require(self._metric_favorite_operations[operation] == requested, 409, "conflicting_retry")
                    return 200, {"active": active, "revision": revision}
                require(requested[1] == revision, 409, "favorite_revision_conflict")
                require(len(self._metric_favorite_operations) < 1024, 429, "fixture_limit")
                self._metric_favorite_operations[operation] = requested
                self._metric_favorite_states[actor] = (requested[0], revision + 1)
                return 200, {"active": requested[0], "revision": revision + 1}

            raise Rejection(404, "unknown_route")
