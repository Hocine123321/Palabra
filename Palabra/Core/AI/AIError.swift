import Foundation

/// Every way a Google AI call, or the content it returns, can fail — with the message,
/// retryability, and suggested recovery the UI needs. Never constructed from guesswork:
/// each case documents the exact trigger in the design spec (§7 error taxonomy).
enum AIError: Error, Equatable, Sendable {
    case missingAPIKey
    case noModelSelected
    case modelUnavailable(String)
    case offline
    case timeout
    case invalidAPIKey
    case permissionDenied
    case rateLimited
    /// Daily / billing quota is used up: waiting minutes will not help.
    case quotaExhausted
    case serverError(Int)
    case blocked(String?)
    case truncated
    case malformedResponse
    case validationFailed([String])
    case emptyCatalogue
    /// The chosen model takes text only, and the request carried a picture.
    case imagesUnsupported
    /// The request was cancelled by the caller (a screen closed, a task was cancelled). Not a failure of the service.
    case cancelled
    case unknown(Int?, String)

    enum Recovery: Equatable, Sendable {
        case retry
        case openSettings
        case chooseModel
    }

    var isRetryable: Bool {
        switch self {
        case .missingAPIKey, .noModelSelected, .modelUnavailable, .invalidAPIKey, .permissionDenied, .blocked, .cancelled, .imagesUnsupported:
            return false
        case .offline, .timeout, .rateLimited, .serverError, .truncated, .malformedResponse, .validationFailed, .emptyCatalogue, .unknown:
            return true
        case .quotaExhausted:
            return false
        }
    }

    var recovery: Recovery? {
        switch self {
        case .missingAPIKey, .invalidAPIKey, .permissionDenied, .quotaExhausted:
            return .openSettings
        case .noModelSelected, .modelUnavailable, .emptyCatalogue, .imagesUnsupported:
            return .chooseModel
        case .offline, .timeout, .rateLimited, .serverError, .truncated, .malformedResponse, .validationFailed, .unknown:
            return .retry
        case .blocked, .cancelled:
            return nil
        }
    }

    /// A provider's error text saying the model takes no pictures. Only meaningful for a request that carried one.
    static func saysImagesAreRefused(_ message: String) -> Bool {
        let lower = message.lowercased()
        return ["support image input", "does not support image", "doesn't support image", "not support images",
                "image input is not", "images are not supported", "image is not supported", "does not support vision",
                "vision is not supported", "not a vision model", "not a multimodal", "not multimodal",
                "content must be a string"].contains(where: lower.contains)
    }

    var userMessage: String {
        switch self {
        case .missingAPIKey:
            return "Add your API key in Settings to use AI features."
        case .noModelSelected:
            return "Choose an AI model in Settings."
        case .modelUnavailable(let id):
            return "The model \"\(id)\" is no longer available. Choose another in Settings."
        case .offline:
            return "You're offline. Check your connection and try again."
        case .timeout:
            return "The request took too long. Try again."
        case .invalidAPIKey:
            return "That API key isn't valid. Check it in Settings."
        case .permissionDenied:
            return "Your API key doesn't have permission for this request."
        case .rateLimited:
            return "You've hit the provider's rate limit. Wait a moment and try again."
        case .quotaExhausted:
            return "This API key has used up its quota. Add a fallback key in Settings, or try again later."
        case .serverError:
            return "The provider's servers had a problem. Try again in a bit."
        case .blocked(let reason):
            if let reason, !reason.isEmpty {
                return "The response was blocked (\(reason))."
            }
            return "The response was blocked."
        case .truncated:
            return "The response was cut off before it finished. Try again."
        case .malformedResponse:
            return "The AI response couldn't be read. Try again."
        case .validationFailed:
            return "The AI response was incomplete. Try again."
        case .emptyCatalogue:
            return "No usable models were returned."
        case .imagesUnsupported:
            return "This model can't read images. Choose a model that can in Settings."
        case .cancelled:
            return "The request was cancelled."
        case .unknown(_, let message):
            return message.isEmpty ? "Something went wrong. Try again." : message
        }
    }
}
