import Foundation

/// A durable operation intent for a seller's private listing and its public
/// projection. This file only plans operations; it cannot read/write CloudKit.
/// Each step is acknowledged only after a successful, reconciled server result.
struct KutanaSellerLifecycle: Codable, Sendable {
    enum State: String, Codable, Sendable {
        case draft, published, archived, soldVisible
    }

    enum Action: String, Codable, Sendable {
        case edit, publish, withdraw, relist, markSold
    }

    enum Step: String, Codable, Sendable {
        case savePrivateSnapshot, commitPrivateState
        case createPublicProjection, updatePublicProjection, markPublicSold
        case deletePublicProjection, confirmPublicProjectionAbsent
    }

    enum Failure: Error, Equatable {
        case unsupportedTransition, unexpectedAcknowledgement, notFinished
    }

    let operationID: UUID
    let listingID: UUID
    let originalState: State
    let finalState: State
    private let steps: [Step]
    private(set) var completedStepCount = 0

    init(listingID: UUID, state: State, action: Action, operationID: UUID = UUID()) throws {
        self.operationID = operationID
        self.listingID = listingID
        originalState = state
        switch (state, action) {
        case (.draft, .edit), (.archived, .edit):
            finalState = state
            steps = [.savePrivateSnapshot, .commitPrivateState]
        case (.published, .edit):
            finalState = .published
            steps = [.savePrivateSnapshot, .updatePublicProjection, .commitPrivateState]
        case (.draft, .publish), (.archived, .relist):
            finalState = .published
            steps = [.savePrivateSnapshot, .createPublicProjection, .commitPrivateState]
        case (.published, .withdraw), (.soldVisible, .withdraw):
            finalState = .archived
            steps = [.savePrivateSnapshot, .deletePublicProjection,
                     .confirmPublicProjectionAbsent, .commitPrivateState]
        case (.published, .markSold):
            finalState = .soldVisible
            steps = [.savePrivateSnapshot, .markPublicSold, .commitPrivateState]
        default:
            throw Failure.unsupportedTransition
        }
    }

    var next: Step? { steps.indices.contains(completedStepCount) ? steps[completedStepCount] : nil }

    mutating func acknowledge(_ step: Step) throws {
        guard next == step else { throw Failure.unexpectedAcknowledgement }
        completedStepCount += 1
    }

    func result() throws -> State {
        guard completedStepCount == steps.count else { throw Failure.notFinished }
        return finalState
    }
}
