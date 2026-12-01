#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swiftc -frontend -parse $(find iOS -name '*.swift' -print)
swiftc -parse-as-library iOS/KUTANA/Core/Domain/Models.swift Tests/domain_smoke.swift -o /tmp/kutana-domain-smoke
/tmp/kutana-domain-smoke
swiftc -parse-as-library iOS/KUTANA/Core/Domain/Models.swift iOS/KUTANA/Core/Domain/Drafts.swift iOS/KUTANA/Core/Networking/Backend.swift iOS/KUTANA/Core/Networking/AuthService.swift Tests/HTTPBodyFixture.swift Tests/network_smoke.swift -o /tmp/kutana-network-smoke
/tmp/kutana-network-smoke

swiftc -parse-as-library iOS/KUTANA/Core/Domain/Models.swift iOS/KUTANA/Core/Domain/Drafts.swift iOS/KUTANA/Core/Networking/Backend.swift Tests/HTTPBodyFixture.swift Tests/drafts_smoke.swift -o /tmp/kutana-drafts-smoke
/tmp/kutana-drafts-smoke

swiftc -parse-as-library iOS/KUTANA/Core/Domain/Models.swift iOS/KUTANA/Core/Domain/Drafts.swift iOS/KUTANA/Core/Networking/Backend.swift iOS/KUTANA/Core/Networking/AccessTokenMetadata.swift Tests/HTTPBodyFixture.swift Tests/chat_smoke.swift -o /tmp/kutana-chat-smoke
/tmp/kutana-chat-smoke


swiftc -parse-as-library iOS/KUTANA/Core/Domain/Models.swift iOS/KUTANA/Core/Domain/Drafts.swift iOS/KUTANA/Core/Networking/Backend.swift Tests/HTTPBodyFixture.swift Tests/publications_smoke.swift -o /tmp/kutana-publications-smoke
/tmp/kutana-publications-smoke

swiftc -parse-as-library iOS/KUTANA/Core/CloudKit/KutanaQuickInboxFeedback.swift Tests/quick_inbox_feedback.swift -o /tmp/kutana-quick-inbox-feedback
/tmp/kutana-quick-inbox-feedback
echo "Quick application inbox feedback: OK"
