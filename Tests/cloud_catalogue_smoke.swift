import CloudKit
import CoreGraphics
import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers

@main struct CloudCatalogueSmoke {
    static func main() async throws {
        let place = PublicationPlace(country: "Congo-Brazzaville", city: "Brazzaville", district: "Moungali")
        let shortJob = try JobDraftInput(title: "RH", company: "AB", city: place.city, contract: "CDI",
                                        description: "Poste RH.", publicLocation: place, workRhythm: "une semaine sur deux")
        precondition(shortJob.p_description == "Poste RH.\n\nLieu : Brazzaville, Moungali, Congo-Brazzaville\n\nRythme : une semaine sur deux")
        let longDescription = String(repeating: "x", count: 12_500)
        let longListing = try ListingDraftInput(category: "Jeux et consoles", title: "Jeu", description: longDescription,
                                                city: place.city, price: "500", publicLocation: place)
        precondition(longListing.p_description.hasPrefix(longDescription))
        let legacyListing = try ListingDraftInput(category: "Autres", title: "Objet", description: "Une ancienne description.",
                                                  city: place.city, price: "500")
        precondition(legacyListing.p_category == "Autres" && ListingCategories.title(legacyListing.p_category) == "Autre")
        try await KutanaPrivateConversationRouteSmoke.verify()
        try KutanaPrivateApplicationAccessSmoke.verify()
        var writes = 0
        let existing = SecureTokenStore.write(update: { writes += 1; return errSecSuccess },
                                               insert: { writes += 100; return errSecSuccess })
        precondition(existing == errSecSuccess && writes == 1)
        let denied = SecureTokenStore.write(update: { writes += 1; return errSecInteractionNotAllowed },
                                             insert: { writes += 100; return errSecSuccess })
        precondition(denied == errSecInteractionNotAllowed && writes == 2)
        var attempts = 0
        let raced = SecureTokenStore.write(update: {
            attempts += 1
            return attempts == 1 ? errSecItemNotFound : errSecSuccess
        }, insert: { errSecDuplicateItem })
        precondition(raced == errSecSuccess && attempts == 2)

        try await verifyPublicCatalogueAndCoverCache()
        let old = KutanaCloudSearch(text: "Ancienne")
        let next = KutanaCloudSearch(text: "Nouvelle")
        precondition(!KutanaCatalogueResults.canShow(loaded: old, requested: next, inFixtures: false))
        precondition(KutanaCatalogueResults.canShow(loaded: next, requested: next, inFixtures: false))
        precondition(KutanaCatalogueResults.canShow(loaded: nil, requested: next, inFixtures: true))

        let cvBytes = NSMutableData()
        guard let consumer = CGDataConsumer(data: cvBytes as CFMutableData) else {
            fatalError("Unable to prepare a synthetic PDF")
        }
        var pageBox = CGRect(x: 0, y: 0, width: 100, height: 100)
        guard let context = CGContext(consumer: consumer, mediaBox: &pageBox, nil) else {
            fatalError("Unable to open synthetic PDF")
        }
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 5, y: 5, width: 10, height: 10))
        context.endPDFPage()
        context.closePDF()
        let pdf = try KutanaApplicationPDF(bytes: cvBytes as Data)
        precondition(pdf.pageCount == 1 && !pdf.bytes.isEmpty)
        let applicant = CKRecord.ID(recordName: "synthetic-attempt-applicant")
        let recruiter = CKRecord.ID(recordName: "synthetic-attempt-recruiter")
        let auditJobID = UUID(), attemptID = UUID()
        let attempt = KutanaPrivateApplicationTransfer.Attempt(id: attemptID, recruiter: recruiter, document: pdf)
        let encodedAttempt = try JSONEncoder().encode(attempt)
        let restoredAttempt = try JSONDecoder().decode(KutanaPrivateApplicationTransfer.Attempt.self, from: encodedAttempt)
        let attemptJSON = try JSONSerialization.jsonObject(with: encodedAttempt) as? [String: Any]
        precondition(restoredAttempt == attempt && restoredAttempt.id == attemptID)
        precondition(restoredAttempt.canReuse(recruiter: recruiter, pdf: pdf))
        precondition(!restoredAttempt.canReuse(recruiter: applicant, pdf: pdf))
        let alternate = try KutanaApplicationPDF(bytes: pdf.bytes + Data("\n% distinct synthetic test file\n".utf8))
        precondition(alternate.pageCount == pdf.pageCount && !restoredAttempt.canReuse(recruiter: recruiter, pdf: alternate))
        precondition(Set(attemptJSON?.keys.map { $0 } ?? []) == ["id", "documentProof", "recruiterProof", "pageCount"])
        precondition(!String(decoding: encodedAttempt, as: UTF8.self).contains(recruiter.recordName))
        do {
            _ = try restoredAttempt.verification(jobID: auditJobID, applicant: applicant, recruiter: applicant)
            fatalError("Changed recruiter cannot recover a private invitation")
        } catch KutanaPrivateApplicationTransfer.Rejection.recipientChanged {}
        typealias CVAttempt = KutanaPrivateApplicationTransfer.Attempt
        precondition(CVAttempt.key(jobID: auditJobID, applicant: applicant) != CVAttempt.key(jobID: auditJobID, applicant: recruiter))
        precondition(CVAttempt.key(jobID: auditJobID, applicant: applicant) != CVAttempt.key(jobID: UUID(), applicant: applicant))
        do {
            _ = try KutanaApplicationPDF(bytes: Data("plain text.pdf".utf8))
            fatalError("Non-PDF accepted as a CV.")
        } catch KutanaApplicationPDF.Rejection.invalidPDF {}
        do {
            _ = try KutanaApplicationPDF(bytes: Data(repeating: 0, count: KutanaApplicationPDF.maximumBytes + 1))
            fatalError("Oversized attachment accepted.")
        } catch KutanaApplicationPDF.Rejection.tooLarge {}

        let now = Date(timeIntervalSince1970: 2_000_000)
        let owner = UUID()
        let listingID = UUID()
        let listing = CKRecord(recordType: "PublicListing", recordID: .init(recordName: listingID.uuidString))
        listing["state"] = "published" as CKRecordValue
        listing["ownerID"] = owner.uuidString as CKRecordValue
        listing["title"] = "Vélo de test" as CKRecordValue
        listing["details"] = "Donnée fictive destinée aux tests" as CKRecordValue
        listing["category"] = "Véhicules" as CKRecordValue
        listing["city"] = "Brazzaville" as CKRecordValue
        listing["priceXAF"] = NSNumber(value: 25000)
        listing["publishedAt"] = now as CKRecordValue
        listing["expiresAt"] = now.addingTimeInterval(600) as CKRecordValue
        let item = try KutanaCloudDecoding.listing(listing, now: now)
        precondition(item.id == listingID && item.seller_id == owner && item.price_xaf == 25000)
        do {
            _ = try KutanaCloudDecoding.listing(listing, now: now.addingTimeInterval(700))
            fatalError("Expired listing was included")
        } catch KutanaCloudDecoding.InvalidRecord.notPublic {}

        listing["state"] = "draft" as CKRecordValue
        do {
            _ = try KutanaCloudDecoding.listing(listing, now: now)
            fatalError("Draft was included")
        } catch KutanaCloudDecoding.InvalidRecord.notPublic {}

        let jobID = UUID()
        let job = CKRecord(recordType: "PublicJob", recordID: .init(recordName: jobID.uuidString))
        job["state"] = "published" as CKRecordValue
        job["ownerID"] = owner.uuidString as CKRecordValue
        job["title"] = "Offre de test" as CKRecordValue
        job["company"] = "Entreprise fictive" as CKRecordValue
        job["city"] = "Pointe-Noire" as CKRecordValue
        job["contract"] = "CDI" as CKRecordValue
        job["details"] = "Donnée fictive destinée aux tests" as CKRecordValue
        job["publishedAt"] = now as CKRecordValue
        let offer = try KutanaCloudDecoding.job(job)
        precondition(offer.id == jobID && offer.author_id == owner)
        let serverCreator = CKRecord.ID(recordName: "server-creator-test")
        precondition(KutanaCloudCatalogue.isMyPublication(job, expectedID: job.recordID, subject: .job,
                                                         systemCreator: serverCreator, account: serverCreator))
        precondition(!KutanaCloudCatalogue.isMyPublication(job, expectedID: job.recordID, subject: .job,
                                                          systemCreator: nil, account: CKRecord.ID(recordName: owner.uuidString)))
        precondition(!KutanaCloudCatalogue.isMyPublication(job, expectedID: job.recordID, subject: .listing,
                                                          systemCreator: serverCreator, account: serverCreator))
        let importedID = UUID()
        let importedZone = CKRecordZone.ID(zoneName: "cv-" + importedID.uuidString.lowercased(), ownerName: "synthetic-applicant")
        let foreignZone = CKRecordZone.ID(zoneName: "conversation-" + importedID.uuidString.lowercased(), ownerName: "synthetic-peer")
        precondition(KutanaPrivateApplicationTransfer.importedCVRoot(in: importedZone)?.recordName == importedID.uuidString.lowercased())
        precondition(KutanaPrivateApplicationTransfer.importedCVRoot(in: foreignZone) == nil)
        precondition(KutanaPrivateApplicationTransfer.importedCVRoot(
            in: .init(zoneName: "cv-" + importedID.uuidString.lowercased(), ownerName: CKCurrentUserDefaultName)
        ) == nil)
        let routedRecipient = try KutanaCatalogueRecipient.resolve(record: job, expectedID: job.recordID, subject: .job,
                                                                    systemCreator: serverCreator, now: now)
        precondition(routedRecipient == serverCreator && job["ownerID"] as? String != routedRecipient.recordName)
        do {
            try KutanaPrivateApplicationTransfer.validateAccountAndRecipient(applicant: serverCreator, recruiter: serverCreator)
            fatalError("The authenticated recruiter may not apply to their own offer")
        } catch KutanaPrivateApplicationTransfer.Rejection.ownOffer {}
        try KutanaPrivateApplicationTransfer.validateAccountAndRecipient(
            applicant: CKRecord.ID(recordName: "synthetic-other-applicant"), recruiter: serverCreator
        )
        precondition(KutanaCatalogueRecipient.isCurrentAccount(routedRecipient, account: serverCreator))
        precondition(!KutanaCatalogueRecipient.isCurrentAccount(routedRecipient, account: CKRecord.ID(recordName: "another-cloud-creator")))
        do {
            _ = try KutanaCatalogueRecipient.resolve(record: job, expectedID: job.recordID, subject: .job,
                                                     systemCreator: nil, now: now)
            fatalError("A public ownerID must never substitute for a missing system creator.")
        } catch KutanaCatalogueRecipient.Rejection.creatorUnavailable {}
        do {
            _ = try KutanaCatalogueRecipient.resolve(record: job, expectedID: job.recordID, subject: .listing,
                                                     systemCreator: serverCreator, now: now)
            fatalError("Mismatched record type accepted for a private contact.")
        } catch KutanaCatalogueRecipient.Rejection.invalidTarget {}
        do {
            _ = try KutanaCatalogueRecipient.resolve(record: job, expectedID: CKRecord.ID(recordName: UUID().uuidString),
                                                     subject: .job, systemCreator: serverCreator, now: now)
            fatalError("Unexpected record ID accepted for a private contact.")
        } catch KutanaCatalogueRecipient.Rejection.invalidTarget {}
        listing["state"] = "published" as CKRecordValue
        do {
            _ = try KutanaCatalogueRecipient.resolve(record: listing, expectedID: listing.recordID, subject: .listing,
                                                     systemCreator: serverCreator, now: now.addingTimeInterval(700))
            fatalError("Expired listing accepted for a private contact.")
        } catch KutanaCatalogueRecipient.Rejection.invalidTarget {}
        let thread = UUID()
        let outgoingZone = KutanaPrivateCloud.makeZone(kind: .outgoingConversation, id: thread)
        let cvZone = KutanaPrivateCloud.makeZone(kind: .applicationCV, id: thread)
        let separateRecipientZone = KutanaPrivateCloud.makeZone(kind: .outgoingConversation, id: UUID())
        precondition(outgoingZone.zoneID != cvZone.zoneID)
        precondition(outgoingZone.zoneID != separateRecipientZone.zoneID)
        for (kind, zone) in [(KutanaPrivateCloud.Kind.outgoingConversation, outgoingZone), (.applicationCV, cvZone)] {
            let root = KutanaPrivateCloud.makeRoot(kind: kind, id: thread, zone: zone)
            let share = KutanaPrivateCloud.makePrivateShare(for: root)
            precondition(share.publicPermission == .none)
            precondition(root.recordID.zoneID == zone.zoneID)
            switch kind {
            case .outgoingConversation:
                precondition(root.allKeys() == ["schemaVersion"])
                precondition((root["schemaVersion"] as? NSNumber)?.intValue == 1)
            case .applicationCV:
                precondition(root.allKeys().isEmpty)
            }
        }
        let appleOpaqueID = CKRecord.ID(recordName: "synthetic-cloudkit-user")
        let publicAuthor = KutanaPublicRecordFactory.displayID(for: appleOpaqueID)
        precondition(publicAuthor == KutanaPublicRecordFactory.displayID(for: appleOpaqueID))
        precondition(publicAuthor != KutanaPublicRecordFactory.displayID(for: .init(recordName: "other-synthetic-user")))
        let sampleDraft = try ListingDraftInput(category: "Véhicules", title: "Vélo de test",
                                               description: "Une description fictive", city: "Brazzaville", price: "25000")
        let publicListing = KutanaPublicRecordFactory.listing(sampleDraft, id: listingID, displayID: publicAuthor, publishedAt: now)
        let publicFields = Set(["ownerID", "state", "publishedAt", "category", "title", "details", "city", "priceXAF", "expiresAt", "searchPrefixes"])
        precondition(Set(publicListing.allKeys()) == publicFields)
        let decodedPublic = try KutanaCloudDecoding.listing(publicListing, now: now)
        precondition(decodedPublic.seller_id == publicAuthor && decodedPublic.expires_at == now.addingTimeInterval(30 * 24 * 60 * 60))
        let realSeller = try KutanaCatalogueRecipient.resolve(record: publicListing, expectedID: publicListing.recordID,
                                                               subject: .listing, systemCreator: appleOpaqueID, now: now)
        precondition(KutanaCatalogueRecipient.isCurrentAccount(realSeller, account: appleOpaqueID))
        let possibleBuyer = CKRecord.ID(recordName: "anonymous-other-buyer")
        precondition(!KutanaCatalogueRecipient.isCurrentAccount(realSeller, account: possibleBuyer))
        do {
            _ = try KutanaCatalogueRecipient.resolve(record: publicListing, expectedID: publicListing.recordID,
                                                     subject: .listing, systemCreator: nil, now: now)
            fatalError("A writable listing ownerID never proves ownership or routes a message")
        } catch KutanaCatalogueRecipient.Rejection.creatorUnavailable {}
        let review = KutanaCloudPublication.Review(.listing(sampleDraft))
        let unavailable = KutanaCloudPublication(
            accountStatus: { .noAccount },
            creatorID: { fatalError("Should not request identity without an iCloud account") },
            createRecord: { _ in fatalError("Must not publish without an iCloud account") }
        )
        do {
            _ = try await unavailable.publish(review, confirmed: false, now: now)
            fatalError("Must not publish an unconfirmed draft")
        } catch KutanaCloudPublication.Rejection.notConfirmed {}
        do {
            _ = try await unavailable.publish(review, confirmed: true, now: now)
            fatalError("Must not publish without an iCloud account")
        } catch KutanaCloudPublication.Rejection.iCloudUnavailable {}

        let publisher = KutanaCloudPublication(
            accountStatus: { .available },
            creatorID: { appleOpaqueID },
            createRecord: { record in
                precondition(Set(record.allKeys()) == publicFields)
                precondition(record.recordChangeTag == nil)
                let item = try KutanaCloudDecoding.listing(record, now: now)
                precondition(item.seller_id == publicAuthor)
                return .init(id: record.recordID, creator: appleOpaqueID, kind: record.recordType, state: "published")
            }
        )
        let first = try await publisher.publish(review, confirmed: true, now: now)
        let replay = try await publisher.publish(review, confirmed: true, now: now)
        precondition(first == replay, "A repeated confirmation must target the same record")
        let differentCreator = KutanaCloudPublication(
            accountStatus: { .available },
            creatorID: { appleOpaqueID },
            createRecord: { .init(id: $0.recordID, creator: .init(recordName: "other-synthetic-user"), kind: $0.recordType, state: "published") }
        )
        do {
            _ = try await differentCreator.publish(review, confirmed: true, now: now)
            fatalError("Must not report success for the wrong creator")
        } catch KutanaCloudPublication.Rejection.unexpectedSavedRecord {}
        precondition(!KutanaCloudPublication.shouldSignalSuccess(from: false, to: false))
        precondition(KutanaCloudPublication.shouldSignalSuccess(from: false, to: true))
        precondition(!KutanaCloudPublication.shouldSignalSuccess(from: true, to: true))
        precondition(!KutanaCloudPublication.shouldSignalSuccess(from: true, to: false))
        try await verifyPublicationRecovery(job: shortJob, creator: appleOpaqueID)
        let chosenRecipient = CKRecord.ID(recordName: "synthetic-recipient")
        let reviewedShare = KutanaPrivateInvitation.Review(kind: .applicationCV, recipientID: chosenRecipient)
        let mockURL = URL(fileURLWithPath: "/dev/null")
        let inviter = KutanaPrivateInvitation(
            accountStatus: { .available },
            ownerID: { appleOpaqueID },
            savePrivateShare: { review, owner in
                precondition(review.kind == .applicationCV && review.recipientID == chosenRecipient)
                precondition(owner == appleOpaqueID)
                return mockURL
            }
        )
        do {
            _ = try await inviter.prepare(reviewedShare, confirmed: false)
            fatalError("Must not create an unconfirmed share")
        } catch KutanaPrivateInvitation.Rejection.notConfirmed {}
        do {
            _ = try await inviter.prepare(.init(kind: .applicationCV, recipientID: appleOpaqueID), confirmed: true)
            fatalError("Must not invite the owner")
        } catch KutanaPrivateInvitation.Rejection.invalidRecipient {}
        let invite = try await inviter.prepare(reviewedShare, confirmed: true)
        precondition(invite == mockURL)
        let initialPage = (1...50).map { index in
            JobRecord(id: UUID(), author_id: owner, title: "Offre \(index)", company: "Entreprise fictive",
                      city: "Brazzaville", contract_type: "CDI", description: "Donnée fictive",
                      status: "published", created_at: now)
        }
        let late = JobRecord(id: UUID(), author_id: owner, title: "Assistant logistique",
                             company: "Service fictif", city: "Pointe-Noire", contract_type: "CDD",
                             description: "Donnée fictive", status: "published", created_at: now)
        let query = "logistique Pointe"
        func visible(_ jobs: [JobRecord]) -> [UUID] {
            jobs.filter { KutanaCatalogueResults.matches(query, values: [$0.title, $0.city]) }.map(\.id)
        }
        precondition(visible(initialPage).isEmpty)
        let extended = KutanaCatalogueResults.merge(initialPage, with: [initialPage[4], late])
        precondition(extended.count == 51 && visible(extended) == [late.id])
        precondition(KutanaCatalogueResults.matches("refrigerateur occasion", values: ["Réfrigérateur d’occasion"]))
        let indexed = KutanaCloudSearch.prefixes(["Réfrigérateur 250 L", "Pointe-Noire"])
        precondition(indexed.contains("refrig") && indexed.contains("point") && indexed.contains("noir"))
        precondition(!indexed.contains("frig") && !indexed.contains("moungali"))
        let search = KutanaCloudSearch(text: "Réfrig Pointe-Noire", filter: "Électroménager")
        precondition(Set(search.tokens) == Set(["refrig", "pointe", "noire"]))
        let searchable = NSMutableDictionary(dictionary: ["state": "published",
                                                           "category": "Électroménager",
                                                           "searchPrefixes": indexed])
        let predicate = search.predicate(base: NSPredicate(format: "state == %@", "published"), filterKey: "category")
        precondition(predicate.evaluate(with: searchable))
        searchable["category"] = "Mode"
        precondition(!predicate.evaluate(with: searchable))
        // Synthetic pixels with embedded metadata mimic a selected image.
        let color = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: color,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("Context") }
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        let fixtureBytes = NSMutableData()
        guard let fixtureImage = context.makeImage(),
              let fixtureWriter = CGImageDestinationCreateWithData(fixtureBytes as CFMutableData,
                                             UTType.jpeg.identifier as CFString, 1, nil) else { fatalError("Fixture") }
        CGImageDestinationAddImage(fixtureWriter, fixtureImage, [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Fictional original metadata"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1.0, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 1.0, kCGImagePropertyGPSLongitudeRef: "E"]
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(fixtureWriter))
        let photo = try KutanaListingPhotoDraft(data: fixtureBytes as Data)
        let validCover = try KutanaCloudListingMedia.validatedJPEG(photo.thumbnail, maximumBytes: 180_000)
        precondition(validCover == photo.thumbnail)
        do {
            _ = try KutanaCloudListingMedia.validatedJPEG(fixtureBytes as Data, maximumBytes: 180_000)
            fatalError("Must reject a photo that exceeds the thumbnail pixel contract")
        } catch KutanaCloudListingMedia.MediaError.invalidAsset {}
        do {
            _ = try KutanaCloudListingMedia.validatedJPEG(Data("not an image".utf8), maximumBytes: 1_500_000)
            fatalError("Must reject a non-image before presenting it")
        } catch KutanaCloudListingMedia.MediaError.invalidAsset {}

        for data in [photo.jpeg, photo.thumbnail] {
            guard let input = CGImageSourceCreateWithData(data as CFData, nil),
                  let metadata = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any]
            else { fatalError("Reencoded photo is invalid") }
            precondition(metadata[kCGImagePropertyGPSDictionary] == nil)
            let exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any]
            precondition(exif?[kCGImagePropertyExifUserComment] == nil)
        }
        precondition(photo.jpeg.count < 1_500_000 && photo.thumbnail.count < 180_000)
        do {
            _ = try KutanaListingPhotoDraft(data: Data("invalid".utf8))
            fatalError("Must reject invalid photo data")
        } catch KutanaListingPhotoDraft.PhotoError.unsupported {}
        let mediaDirectory = try KutanaCloudListingMedia.prepare([photo], for: publicListing)
        precondition(mediaDirectory != nil)
        precondition((publicListing[KutanaCloudListingMedia.countKey] as? Int) == 1)
        let coverBytes = try KutanaCloudListingMedia.read(publicListing[KutanaCloudListingMedia.coverKey] as? CKAsset,
                                                          maximumBytes: 180_000)
        let galleryBytes = try KutanaCloudListingMedia.read(publicListing["photo1"] as? CKAsset, maximumBytes: 1_500_000)
        precondition(coverBytes == photo.thumbnail && galleryBytes == photo.jpeg)
        let completeGallery = try KutanaCloudListingMedia.readGallery(from: publicListing)
        precondition(completeGallery == [photo.jpeg])
        // An invalid second asset must not erase the first photo.
        guard let mediaDirectory else { fatalError("Missing staging directory") }
        let corrupt = mediaDirectory.appendingPathComponent("corrupt.jpg")
        try Data("invalid".utf8).write(to: corrupt)
        publicListing[KutanaCloudListingMedia.countKey] = NSNumber(value: 2)
        publicListing["photo2"] = CKAsset(fileURL: corrupt)
        let partialGallery = try KutanaCloudListingMedia.readGallery(from: publicListing)
        precondition(partialGallery == [photo.jpeg])
        publicListing["photo1"] = nil
        let fallbackGallery = try KutanaCloudListingMedia.readGallery(from: publicListing)
        precondition(fallbackGallery == [photo.thumbnail])
        publicListing[KutanaCloudListingMedia.coverKey] = nil
        do {
            _ = try KutanaCloudListingMedia.readGallery(from: publicListing)
            fatalError("Unreadable photos should permit retry, not appear absent")
        } catch KutanaCloudListingMedia.MediaError.invalidAsset {}
        // Restore the contract fixture for later unrelated tests.
        publicListing[KutanaCloudListingMedia.countKey] = NSNumber(value: 1)
        publicListing["photo1"] = CKAsset(fileURL: mediaDirectory.appendingPathComponent("photo1.jpg"))
        publicListing["photo2"] = nil
        publicListing[KutanaCloudListingMedia.coverKey] = CKAsset(fileURL: mediaDirectory.appendingPathComponent("coverPhoto.jpg"))
        KutanaCloudListingMedia.remove(mediaDirectory)
        precondition(!FileManager.default.fileExists(atPath: mediaDirectory.path))
        context.setFillColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        let secondFixture = NSMutableData()
        guard let secondImage = context.makeImage(),
              let secondWriter = CGImageDestinationCreateWithData(secondFixture as CFMutableData,
                       UTType.jpeg.identifier as CFString, 1, nil) else { fatalError("Second photo") }
        CGImageDestinationAddImage(secondWriter, secondImage, nil)
        precondition(CGImageDestinationFinalize(secondWriter))
        let secondPhoto = try KutanaListingPhotoDraft(data: secondFixture as Data)
        let fileInput = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fileInput) }
        try (secondFixture as Data).write(to: fileInput)
        let boundedImport = try KutanaListingPhotoDraft(file: fileInput)
        precondition(boundedImport.jpeg == secondPhoto.jpeg && boundedImport.thumbnail == secondPhoto.thumbnail)
        let file = try FileHandle(forWritingTo: fileInput)
        try file.truncate(atOffset: UInt64(KutanaListingPhotoDraft.maximumSourceBytes + 1))
        try file.close()
        do {
            _ = try KutanaListingPhotoDraft(file: fileInput)
            fatalError("Oversized photo accepted from Photos transfer file")
        } catch KutanaListingPhotoDraft.PhotoError.oversized {}
        let incidentListing = try ListingDraftInput(category: "Électroménager", title: "TEST",
            description: "Ceci est un tst", city: "Brazzaville", price: "2500", publicLocation: place)
        let reviewedMedia = KutanaCloudPublication.Review(.listing(incidentListing, photos: [photo, secondPhoto]))
        let publishingMedia = KutanaCloudPublication(
            accountStatus: { .available },
            creatorID: { appleOpaqueID },
            createRecord: { record in
                let cover = try KutanaCloudListingMedia.read(record[KutanaCloudListingMedia.coverKey] as? CKAsset,
                                                             maximumBytes: 180_000)
                let image = try KutanaCloudListingMedia.read(record["photo1"] as? CKAsset, maximumBytes: 1_500_000)
                let second = try KutanaCloudListingMedia.read(record["photo2"] as? CKAsset, maximumBytes: 1_500_000)
                precondition(cover == photo.thumbnail && image == photo.jpeg && second == secondPhoto.jpeg)
                precondition(image != second)
                precondition(record["priceXAF"] as? Int64 == 2500)
                precondition(record["title"] as? String == "TEST")
                precondition(record["category"] as? String == "Électroménager")
                precondition(record["photoCount"] as? Int == 2)
                precondition(Set(record.allKeys()) == publicFields.union(["coverPhoto", "photo1", "photo2", "photoCount"]))
                return .init(id: record.recordID, creator: appleOpaqueID, kind: record.recordType, state: "published")
            }
        )
        _ = try await publishingMedia.publish(reviewedMedia, confirmed: true, now: now)
        let photoScope = "synthetic-audit-" + UUID().uuidString
        defer { KutanaCloudPublication.acknowledge(reviewedMedia.id, kind: .listing, scope: photoScope) }
        _ = try await publishingMedia.publish(reviewedMedia, confirmed: true, scope: photoScope, now: now)
        let reconciliationOnly = KutanaCloudPublication(
            accountStatus: { .available },
            creatorID: { appleOpaqueID },
            createRecord: { _ in fatalError("No second CloudKit write after positive read-back") },
            fetchRecord: { id in .init(id: id, creator: appleOpaqueID, kind: "PublicListing", state: "published") },
            prepareMedia: { _, _ in fatalError("Never re-stage photos for an existing receipt") }
        )
        let resumedPhotoID = try await reconciliationOnly.publish(reviewedMedia, confirmed: true, scope: photoScope, now: now)
        precondition(resumedPhotoID == reviewedMedia.id)
        let changingAccount = PublicationAccountSwitch(first: appleOpaqueID, second: applicant)
        let switchedPublisher = KutanaCloudPublication(
            accountStatus: { .available },
            creatorID: { await changingAccount.next() },
            createRecord: { _ in fatalError("No write under another iCloud account") }
        )
        do {
            _ = try await switchedPublisher.publish(reviewedMedia, confirmed: true, now: now)
            fatalError("Account switch must stop publication before write")
        } catch KutanaCloudPublication.Rejection.iCloudUnavailable {}
        do {
            let oversizedReview = KutanaCloudPublication.Review(.listing(sampleDraft, photos: Array(repeating: photo, count: 6)))
            _ = try await publishingMedia.publish(oversizedReview, confirmed: true, now: now)
            fatalError("Must not call transport with more than five photos")
        } catch KutanaCloudPublication.Rejection.localPreparationFailed {}
        var withdraw = try KutanaSellerLifecycle(listingID: listingID, state: .published, action: .withdraw)
        precondition(withdraw.next == .savePrivateSnapshot)
        do {
            try withdraw.acknowledge(.deletePublicProjection)
            fatalError("Must not remove public data before the private snapshot exists")
        } catch KutanaSellerLifecycle.Failure.unexpectedAcknowledgement {}
        try withdraw.acknowledge(.savePrivateSnapshot)
        try withdraw.acknowledge(.deletePublicProjection)
        // An interruption between databases can be resumed with the same operation.
        let restored = try JSONDecoder().decode(KutanaSellerLifecycle.self, from: JSONEncoder().encode(withdraw))
        precondition(restored.operationID == withdraw.operationID && restored.next == .confirmPublicProjectionAbsent)
        do {
            _ = try restored.result()
            fatalError("Must not declare the listing archived while public absence is unverified")
        } catch KutanaSellerLifecycle.Failure.notFinished {}
        try withdraw.acknowledge(.confirmPublicProjectionAbsent)
        try withdraw.acknowledge(.commitPrivateState)
        let archived = try withdraw.result()
        precondition(archived == .archived)
        var relist = try KutanaSellerLifecycle(listingID: listingID, state: archived, action: .relist)
        try relist.acknowledge(.savePrivateSnapshot)
        precondition(relist.next == .createPublicProjection)
        var sold = try KutanaSellerLifecycle(listingID: listingID, state: .published, action: .markSold)
        try sold.acknowledge(.savePrivateSnapshot)
        precondition(sold.next == .markPublicSold)
        let archiveIntent = try KutanaSellerLifecycle(listingID: listingID, state: .published, action: .withdraw)
        let snapshot = KutanaPrivateSellerArchive.Snapshot(lifecycle: archiveIntent, input: sampleDraft, photos: [photo])
        let archive = KutanaPrivateSellerArchive(
            accountStatus: { .available },
            userID: { appleOpaqueID },
            savePrivateRecord: { record, zone, revision in
                precondition(record.recordType == "PrivateSellerListing")
                precondition(record.recordID.zoneID == zone.zoneID)
                precondition(record.recordID.zoneID != publicListing.recordID.zoneID)
                precondition(record["searchPrefixes"] == nil && record["ownerID"] == nil && record["publishedAt"] == nil)
                precondition(revision == "prior-revision")
                guard let bytes = record["operation"] as? Data else { fatalError("Missing private intent") }
                let savedIntent = try JSONDecoder().decode(KutanaSellerLifecycle.self, from: bytes)
                precondition(savedIntent.next == .savePrivateSnapshot && savedIntent.operationID == archiveIntent.operationID)
                let preservedCover = try KutanaCloudListingMedia.read(record[KutanaCloudListingMedia.coverKey] as? CKAsset, maximumBytes: 180_000)
                precondition(preservedCover == photo.thumbnail)
                return .init(id: record.recordID, creator: appleOpaqueID, revision: "new-revision")
            }
        )
        do {
            _ = try await archive.preserve(snapshot, confirmed: false)
            fatalError("Unconfirmed seller archive write")
        } catch KutanaPrivateSellerArchive.Rejection.notConfirmed {}
        let archiveReceipt = try await archive.preserve(snapshot, confirmed: true, expectedRevision: "prior-revision")
        precondition(archiveReceipt.revision == "new-revision")
        let journalRecord = try KutanaPrivateSellerArchive.makeRecord(snapshot, in: KutanaPrivateSellerArchive.zone())
        let restoredIntent = try KutanaPrivateSellerArchive.decodeIntent(record: journalRecord,
                                         requestedID: journalRecord.recordID, listingID: listingID, revision: "revision-1")
        precondition(restoredIntent.lifecycle.operationID == archiveIntent.operationID)
        precondition(restoredIntent.lifecycle.next == .savePrivateSnapshot)
        do {
            _ = try KutanaPrivateSellerArchive.decodeIntent(record: journalRecord,
                                             requestedID: publicListing.recordID, listingID: listingID, revision: "revision-1")
            fatalError("Public record identifier crossed archive boundary")
        } catch KutanaPrivateSellerArchive.Rejection.invalidScope {}
        let otherAccount = CKRecord.ID(recordName: "unrelated-fixture-account")
        do {
            _ = try await archive.recoverIntent(listingID: listingID, expectedOwner: otherAccount)
            fatalError("Must not recover listing from a different account")
        } catch KutanaPrivateSellerArchive.Rejection.invalidScope {}
        let participantID = CKRecord.ID(recordName: "fictional-recruiter")
        let outgoingRoot = KutanaPrivateCloud.makeRoot(kind: .outgoingConversation, id: thread, zone: outgoingZone)
        let outgoingStream = KutanaPrivateMessage.Stream(rootID: outgoingRoot.recordID, senderID: appleOpaqueID,
                                                        recipientID: participantID)
        let messageDraft = try KutanaPrivateMessage.Draft(text: "  Échange fictif pour le poste  ")
        let privateMessage = try KutanaPrivateMessage.makeRecord(messageDraft, stream: outgoingStream, at: now)
        precondition(privateMessage.parent?.recordID == outgoingRoot.recordID)
        precondition(privateMessage.recordID.zoneID == outgoingZone.zoneID)
        precondition(privateMessage["body"] as? String == "Échange fictif pour le poste")
        precondition(Set(privateMessage.allKeys()) == Set(["body", "sentAt"]))
        let cvRoot = KutanaPrivateCloud.makeRoot(kind: .applicationCV, id: thread, zone: cvZone)
        do {
            let cvStream = KutanaPrivateMessage.Stream(rootID: cvRoot.recordID, senderID: appleOpaqueID,
                                                      recipientID: participantID)
            _ = try KutanaPrivateMessage.makeRecord(messageDraft, stream: cvStream, at: now)
            fatalError("Must not attach a message to a CV zone")
        } catch KutanaPrivateMessage.Rejection.invalidStream {}
        do {
            _ = try KutanaPrivateMessage.Draft(text: String(repeating: "x", count: 2001))
            fatalError("Must reject an oversized message")
        } catch KutanaPrivateMessage.Rejection.invalidText {}
        let avatarDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: avatarDirectory) }
        let avatars = KutanaLocalAvatar(directory: avatarDirectory)
        let avatarKey = KutanaLocalAvatar.key(for: "fictional-apple-account")
        let wrongKey = KutanaLocalAvatar.key(for: "distinct-fictional-apple-account")
        try avatars.save(photo.thumbnail, for: avatarKey)
        let savedAvatar = try avatars.load(for: avatarKey)
        let unrelatedAvatar = try avatars.load(for: wrongKey)
        precondition(savedAvatar == photo.thumbnail && unrelatedAvatar == nil)
        try avatars.remove(for: avatarKey)
        let clearedAvatar = try avatars.load(for: avatarKey)
        precondition(clearedAvatar == nil)
        try avatars.save(photo.thumbnail, for: avatarKey)
        let legacyProfile = try avatars.loadProfile(for: avatarKey)
        precondition(legacyProfile.displayName.isEmpty && legacyProfile.photo == photo.thumbnail)
        let firstSave = try avatars.saveProfile(
            KutanaLocalProfile(givenName: "  Élise  Marie ", familyName: " N’Goma-Test ", photo: legacyProfile.photo),
            for: avatarKey)
        precondition(firstSave.displayName == "Élise Marie N’Goma-Test")
        let persisted = try avatars.loadProfile(for: avatarKey)
        let otherProfile = try avatars.loadProfile(for: wrongKey)
        precondition(persisted == firstSave && otherProfile == KutanaLocalProfile())
        do {
            _ = try avatars.saveProfile(KutanaLocalProfile(givenName: "  ", familyName: "N’Goma-Test"), for: avatarKey)
            fatalError("Must reject an incomplete name without overwriting the profile")
        } catch KutanaLocalAvatar.ProfileError.incompleteName {}
        do {
            _ = try avatars.saveProfile(KutanaLocalProfile(givenName: String(repeating: "é", count: 81), familyName: "Nom"), for: avatarKey)
            fatalError("Must reject an oversized name")
        } catch KutanaLocalAvatar.ProfileError.invalidName {}
        let preserved = try avatars.loadProfile(for: avatarKey)
        precondition(preserved == firstSave)
        let edited = try avatars.saveProfile(KutanaLocalProfile(givenName: "Élise", familyName: "林", photo: nil), for: avatarKey)
        let reloaded = try avatars.loadProfile(for: avatarKey)
        precondition(reloaded == edited && reloaded.displayName == "Élise 林" && reloaded.photo == nil)
        let report = try KutanaModerationReport.Draft(subject: .listing(listingID), reason: .misleading,
                                                         details: " Note fictive ")
        let reportRecord = KutanaModerationReport.privateRecord(report, now: now)
        precondition(reportRecord.recordType == "PrivateModerationReport")
        precondition(reportRecord.recordID.zoneID != publicListing.recordID.zoneID)
        precondition(reportRecord.recordID.zoneID != cvZone.zoneID)
        precondition(reportRecord["subjectRef"] as? String == listingID.uuidString.lowercased())
        precondition(reportRecord["details"] as? String == "Note fictive")
        precondition(reportRecord["userEmail"] == nil && reportRecord["messageTranscript"] == nil)
        do {
            _ = try KutanaModerationReport.Draft(subject: .appProblem, reason: .technical, details: "  ")
            fatalError("Must describe the technical issue")
        } catch KutanaModerationReport.Rejection.invalidDetails {}
        let unrelatedConversationReader = KutanaPrivateConversationRead(
            accountStatus: { .available }, currentUser: { otherAccount },
            verifiedRead: { _, _ in fatalError("Unexpected fetch for someone outside the conversation") }
        )
        do {
            _ = try await unrelatedConversationReader.recent(outgoingStream, direction: .incoming)
            fatalError("Non-participant was allowed to read")
        } catch KutanaPrivateConversationRead.Rejection.wrongAccount {}
        let incomingMessage = KutanaPrivateConversationRead.decode(privateMessage, for: outgoingStream,
                                                                     isMine: false, syntheticCreator: appleOpaqueID)
        precondition(incomingMessage?.text == messageDraft.text && incomingMessage?.isMine == false)
        precondition(KutanaPrivateConversationRead.decode(privateMessage, for: outgoingStream,
                                                            isMine: false, syntheticCreator: otherAccount) == nil)
        precondition(KutanaPrivateConversationRead.decode(privateMessage, for: outgoingStream, isMine: false) == nil)
        let messageReview = KutanaPrivateConversationWrite.Review(draft: messageDraft, stream: outgoingStream, sentAt: now)
        let writeMessage = KutanaPrivateConversationWrite(
            accountStatus: { .available }, currentUser: { appleOpaqueID },
            verifiedWrite: { record, reviewedStream in
                precondition(record.parent?.recordID == reviewedStream.rootID)
                precondition(reviewedStream.recipientID == participantID)
                precondition(record["body"] as? String == messageDraft.text)
                precondition(record.recordChangeTag == nil)
                return .init(id: record.recordID, creator: appleOpaqueID)
            }
        )
        do {
            _ = try await writeMessage.send(messageReview, confirmed: false)
            fatalError("Must require explicit user confirmation for a private send")
        } catch KutanaPrivateMessage.Rejection.notConfirmed {}
        let sentFixtureID = try await writeMessage.send(messageReview, confirmed: true)
        precondition(sentFixtureID == messageDraft.id)
        let invalidWriter = KutanaPrivateConversationWrite(
            accountStatus: { .available }, currentUser: { participantID },
            verifiedWrite: { _, _ in fatalError("A reader may not write to the sender's zone") }
        )
        do {
            _ = try await invalidWriter.send(messageReview, confirmed: true)
            fatalError("A reader must not be able to write")
        } catch KutanaPrivateMessage.Rejection.wrongParticipant {}
        let candidate = UUID()
        let otherCandidate = UUID()
        let ownApplication = ApplicationRecord(id: UUID(), job_id: offer.id, candidate_id: candidate,
                                                status: .submitted, created_at: now)
        let anotherApplication = ApplicationRecord(id: UUID(), job_id: offer.id, candidate_id: otherCandidate,
                                                    status: .submitted, created_at: now)
        precondition(KutanaContactPolicy.forJob(offer, member: candidate, privateApplication: nil) == nil)
        precondition(KutanaContactPolicy.forJob(offer, member: candidate, privateApplication: anotherApplication) == nil)
        precondition(KutanaContactPolicy.forJob(offer, member: candidate, privateApplication: ownApplication)
                     == .followUp(job: offer.id, application: ownApplication.id, recruiter: offer.author_id))
        precondition(KutanaContactPolicy.forListing(decodedPublic, member: nil, now: now) == nil)
        precondition(KutanaContactPolicy.forListing(decodedPublic, member: publicAuthor, now: now) == nil)
        precondition(KutanaContactPolicy.forListing(decodedPublic, member: candidate, now: now)
                     == .listing(id: listingID, seller: publicAuthor))
        let recognizedSeller = UUID()
        let distinctBuyers = (0..<5).map { _ in UUID() }
        let verifiedSales = (0..<10).map { index in
            KutanaRecognition.VerifiedSale(id: UUID(), seller: recognizedSeller,
                                          buyer: distinctBuyers[index % 5], confirmedAt: now)
        }
        let sellerReviews = verifiedSales.prefix(5).map {
            KutanaRecognition.Review(receiptID: $0.id, reviewer: $0.buyer, stars: 5, submittedAt: now)
        }
        let sellerScore = KutanaRecognition.seller(recognizedSeller, trustedSales: verifiedSales,
                                                  trustedReviews: sellerReviews, now: now)
        precondition(sellerScore.approvedSales == 10 && sellerScore.distinctReviewers == 5)
        precondition(sellerScore.badges == Set([.topSeller, .appreciatedSeller]))
        let oneReviewScore = KutanaRecognition.seller(recognizedSeller, trustedSales: verifiedSales,
                                                     trustedReviews: Array(sellerReviews.prefix(1)), now: now)
        precondition(!oneReviewScore.badges.contains(.appreciatedSeller))
        let duplicateScore = KutanaRecognition.seller(recognizedSeller, trustedSales: verifiedSales,
                                                     trustedReviews: sellerReviews + sellerReviews, now: now)
        precondition(duplicateScore.distinctReviewers == 0)
        let employer = UUID()
        let maturity = now.addingTimeInterval(-8 * 86_400)
        let applications = (0..<10).map { index in
            KutanaRecognition.VerifiedApplication(id: UUID(), employer: employer, candidate: UUID(),
                                                   submittedAt: maturity,
                                                   firstHumanReplyAt: index < 8 ? maturity.addingTimeInterval(86_400) : nil)
        }
        let employerScore = KutanaRecognition.employer(employer, trustedApplications: applications,
                                                       trustedReviews: [], now: now)
        precondition(employerScore.measurableApplications == 10 && employerScore.replyShare == 0.8)
        precondition(employerScore.badges == Set([.responsiveEmployer]))
        let featuredSources = (0..<8).map { index in
            KutanaFeaturedRotation.Candidate(listing: UUID(), seller: UUID(), isLive: true,
                                              expiresAt: now.addingTimeInterval(10 * 86_400),
                                              recognizedSeller: index < 4, eligibleForDiscovery: index >= 4,
                                              relevanceRank: index)
        }
        let featured = KutanaFeaturedRotation.select(featuredSources, history: [], now: now)
        precondition(featured.count == 5 && Set(featured.map(\.seller)).count == 5)
        precondition(featured.filter { $0.reason == .discovery }.count == 2)
        precondition(featured.filter { $0.reason == .recognition }.count == 2)
        precondition(featured.allSatisfy { $0.endsAt.timeIntervalSince($0.startsAt) == 48 * 3600 })
        let pulled = featured[0]
        let remaining = featuredSources.filter { $0.listing != pulled.listing }
        let during = KutanaFeaturedRotation.select(remaining, history: featured, now: now.addingTimeInterval(3600))
        precondition(during.allSatisfy { $0.listing != pulled.listing })
        let after = KutanaFeaturedRotation.select(featuredSources, history: featured, now: now.addingTimeInterval(3 * 86_400))
        let priorFeaturedSellers = Set(featured.map(\.seller))
        precondition(after.allSatisfy { !priorFeaturedSellers.contains($0.seller) })
        let newAlert = KutanaAlertPolicy.Event(id: UUID(), topic: .messages)
        precondition(KutanaAlertPolicy.preview(for: newAlert, systemAllowsAlerts: false, selectedTopics: [.messages]) == nil)
        precondition(KutanaAlertPolicy.preview(for: newAlert, systemAllowsAlerts: true, selectedTopics: [.sales]) == nil)
        let alert = KutanaAlertPolicy.preview(for: newAlert, systemAllowsAlerts: true, selectedTopics: [.messages])
        precondition(alert?.body == "Tu as un nouveau message.")
        precondition(Set(alert?.localPayload.keys.map { $0 } ?? []) == Set(["topic", "event"]))
        precondition(KutanaWritingPolicy.usesOnlyExistingNumbers("Réfrigérateur 250 L", from: "Frigo 250 L"))
        precondition(!KutanaWritingPolicy.usesOnlyExistingNumbers("À 85000 FCFA", from: "Frigo 250 L"))
        precondition(KutanaWritingPolicy.cleaned("    ", maximum: 120) == nil)
        print("Native CloudKit catalogue decoding: OK (synthetic records; no iCloud account or server used)")
    }

    private static func verifyPublicationRecovery(job: JobDraftInput, creator: CKRecord.ID) async throws {
        let review = KutanaCloudPublication.Review(.job(job))
        let scope = UUID().uuidString
        let stub = PublicationTransportStub()
        let exactID = CKRecord.ID(recordName: review.id.uuidString.lowercased())
        let good = KutanaCloudPublication.SavedRecord(id: exactID, creator: creator, kind: "PublicJob", state: "published")
        func adapter(creatorID: CKRecord.ID = creator) -> KutanaCloudPublication {
            KutanaCloudPublication(accountStatus: { .available }, creatorID: { creatorID },
                                  createRecord: { record in try await stub.save(record) },
                                  fetchRecord: { id in
                                      precondition(id == exactID, "Reconciliation must use the exact attempted ID")
                                      return await stub.read()
                                  })
        }

        do {
            try await adapter().publish(review, confirmed: true, scope: scope)
            fatalError("A lost acknowledgement plus missing read is not success")
        } catch KutanaCloudPublication.Rejection.unexpectedSavedRecord {}
        precondition(KutanaCloudPublication.pending(kind: .job, scope: scope)?.id == review.id)
        let missing = try await adapter().check(review.id, kind: .job, scope: scope)
        precondition(missing == .missing)
        let differentJob = try JobDraftInput(title: "Caisse", company: "AA", city: "Brazzaville", contract: "CDD",
            description: "Brouillon différent.", publicLocation: PublicationPlace(country: "Congo-Brazzaville", city: "Brazzaville", district: ""))
        do {
            try await adapter().publish(.init(.job(differentJob), id: review.id), confirmed: true, scope: scope)
            fatalError("Retry may not replace the original immutable draft")
        } catch KutanaCloudPublication.Rejection.pendingDraftMismatch {}
        do {
            try await adapter().publish(.init(.job(job)), confirmed: true, scope: scope)
            fatalError("Retry may not generate a second record ID")
        } catch KutanaCloudPublication.Rejection.pendingDraftMismatch {}
        do {
            try await adapter(creatorID: CKRecord.ID(recordName: "another-cloud-account"))
                .publish(review, confirmed: true, scope: scope)
            fatalError("Retry must remain tied to the original CloudKit creator")
        } catch KutanaCloudPublication.Rejection.pendingDraftMismatch {}
        await stub.setRecord(.init(id: exactID, creator: creator, kind: "PublicJob", state: "withdrawn"))
        let withdrawn = try await adapter().check(review.id, kind: .job, scope: scope)
        precondition(withdrawn == .unresolved)
        await stub.setRecord(.init(id: exactID, creator: creator, kind: "PublicListing", state: "published"))
        let wrongKind = try await adapter().check(review.id, kind: .job, scope: scope)
        precondition(wrongKind == .unresolved)
        await stub.setRecord(good)
        let verified = try await adapter().check(review.id, kind: .job, scope: scope)
        precondition(verified == .published)
        let wrongReceipt = await KutanaCloudPublication.claimSuccessFeedback(UUID(), kind: .job, scope: scope)
        let firstPulse = await KutanaCloudPublication.claimSuccessFeedback(review.id, kind: .job, scope: scope)
        let reopenedPulse = await KutanaCloudPublication.claimSuccessFeedback(review.id, kind: .job, scope: scope)
        precondition(!wrongReceipt && firstPulse && !reopenedPulse)
        let restored = try await adapter().publish(review, confirmed: true, scope: scope)
        precondition(restored == review.id)
        let writes = await stub.writtenIDs()
        precondition(writes == [exactID], "A verified receipt resolves without any second write")
        KutanaCloudPublication.acknowledge(review.id, kind: .job, scope: scope)
        precondition(KutanaCloudPublication.pending(kind: .job, scope: scope) == nil)
        let acknowledgedPulse = await KutanaCloudPublication.claimSuccessFeedback(review.id, kind: .job, scope: scope)
        precondition(!acknowledgedPulse)

        let retryScope = UUID().uuidString
        await stub.setRecord(nil)
        do {
            try await adapter().publish(review, confirmed: true, scope: retryScope)
            fatalError("First ambiguous attempt should retain the reference")
        } catch KutanaCloudPublication.Rejection.unexpectedSavedRecord {}
        await stub.setAcknowledgement(good)
        let republished = try await adapter().publish(review, confirmed: true, scope: retryScope)
        precondition(republished == review.id)
        let finalWrites = await stub.writtenIDs()
        precondition(finalWrites == [exactID, exactID, exactID], "Even a true retry writes the original ID")
        KutanaCloudPublication.acknowledge(review.id, kind: .job, scope: retryScope)

        // The operation may return a partial acknowledgement even though
        // the authoritative record is already visible via direct lookup.
        let partialScope = UUID().uuidString
        await stub.setAcknowledgement(.init(id: exactID, creator: nil, kind: "PublicJob", state: "published"))
        await stub.setRecord(good)
        let reconciled = try await adapter().publish(review, confirmed: true, scope: partialScope)
        precondition(reconciled == review.id)
        KutanaCloudPublication.acknowledge(review.id, kind: .job, scope: partialScope)
    }

    private static func verifyPublicCatalogueAndCoverCache() async throws {
        typealias Feedback = KutanaCatalogueReadFeedback
        precondition(Feedback(hasMatchingSnapshot: false, isRefreshing: true, currentScopeFailed: false) == .loading)
        precondition(Feedback(hasMatchingSnapshot: false, isRefreshing: false, currentScopeFailed: true) == .unavailable)
        precondition(Feedback(hasMatchingSnapshot: true, isRefreshing: true, currentScopeFailed: false) == .ready)
        precondition(Feedback(hasMatchingSnapshot: true, isRefreshing: false, currentScopeFailed: true) == .stale)

        let now = Date(timeIntervalSince1970: 1_000), photoID = UUID()
        let clock = CoverClock(now)
        let cache = KutanaPublicListingCoverCache(clock: { clock.time() })
        let stub = CoverReadStub()
        let fake = Data([1, 2, 3])
        let until = now.addingTimeInterval(30)
        let load: @Sendable () async throws -> KutanaPublicListingCoverCache.Payload? = {
            await stub.track(photoID)
            try await Task.sleep(for: .milliseconds(20))
            return .init(bytes: fake, expiresAt: until)
        }
        let beforePhotos = await cache.peek(photoID)
        precondition(beforePhotos == nil)
        async let inMarket = cache.read(photoID, using: load)
        async let inFavorites = cache.read(photoID, using: load)
        let (market, favorite) = try await (inMarket, inFavorites)
        precondition(market == fake && favorite == fake)
        let inBoth = try await cache.read(photoID, using: load)
        let placeholder = await cache.peek(photoID)
        let initialReads = await stub.recorded()
        precondition(inBoth == fake && placeholder == fake && initialReads == [photoID])
        clock.advance(31)
        let expiredPreview = await cache.peek(photoID)
        precondition(expiredPreview == nil)
        let expired = try await cache.read(photoID, using: load)
        let refreshes = await stub.recorded()
        precondition(expired == nil && refreshes == [photoID, photoID])

        let failedID = UUID()
        do {
            _ = try await cache.read(failedID) { throw URLError(.notConnectedToInternet) }
            fatalError("Network errors cannot become a successful empty thumbnail.")
        } catch is URLError {}
        let afterReconnect = try await cache.read(failedID) {
            .init(bytes: fake, expiresAt: now.addingTimeInterval(120))
        }
        precondition(afterReconnect == fake)
        clock.advance(91)
        let reloaded = try await cache.read(failedID) {
            .init(bytes: Data([4]), expiresAt: now.addingTimeInterval(200))
        }
        precondition(reloaded == Data([4]))

        let queued = (0..<7).map { _ in UUID() }
        let precache = KutanaPublicListingCoverCache(clock: { clock.time() })
        let prefetches = CoverReadStub()
        await precache.prime([queued[0]] + queued) { id in
            await prefetches.track(id)
            return .init(bytes: fake, expiresAt: now.addingTimeInterval(200))
        }
        for _ in 0..<50 {
            if await prefetches.recorded().count == 4 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let primed = await prefetches.recorded()
        precondition(Set(primed) == Set(queued.prefix(4)))
    }

    private actor CoverReadStub {
        private var items: [UUID] = []
        func track(_ id: UUID) { items.append(id) }
        func recorded() -> [UUID] { items }
    }

    private final class CoverClock: @unchecked Sendable {
        private let lock = NSLock()
        private var timestamp: Date
        init(_ value: Date) { timestamp = value }
        func time() -> Date { lock.withLock { timestamp } }
        func advance(_ seconds: TimeInterval) { lock.withLock { timestamp = timestamp.addingTimeInterval(seconds) } }
    }

    private actor PublicationAccountSwitch {
        var first: CKRecord.ID?
        let second: CKRecord.ID
        init(first: CKRecord.ID, second: CKRecord.ID) { self.first = first; self.second = second }
        func next() -> CKRecord.ID {
            let result = first ?? second
            first = nil
            return result
        }
    }

    private actor PublicationTransportStub {
        private var ids: [CKRecord.ID] = []
        private var record: KutanaCloudPublication.SavedRecord?
        private var acknowledgement: KutanaCloudPublication.SavedRecord?
        func save(_ attempt: CKRecord) throws -> KutanaCloudPublication.SavedRecord {
            ids.append(attempt.recordID)
            guard let acknowledgement else { throw CocoaError(.fileWriteUnknown) }
            return acknowledgement
        }
        func read() -> KutanaCloudPublication.SavedRecord? { record }
        func writtenIDs() -> [CKRecord.ID] { ids }
        func setRecord(_ value: KutanaCloudPublication.SavedRecord?) { record = value }
        func setAcknowledgement(_ value: KutanaCloudPublication.SavedRecord) { acknowledgement = value }
    }

}
