import Foundation

struct CloudBasePhoneChallenge: Equatable {
    let phoneNumber: String
    let verificationID: String
    let expiresAt: Date
    let resendAfter: Date
}

struct CloudBaseCaptcha {
    let token: String
    let imageData: Data
    let expiresAt: Date
}

enum CloudBasePhoneNumber {
    /// The current CloudBase SMS endpoint supports mainland China (+86).
    static func normalize(_ input: String) throws -> String {
        var number = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        if number.hasPrefix("+86") { number.removeFirst(3) }
        guard number.utf8.count == 11, number.utf8.allSatisfy({ (48...57).contains($0) }),
              number.first == "1", let second = number.dropFirst().first, ("3"..."9").contains(String(second)) else {
            throw CloudBaseError.invalidPhoneNumber
        }
        return "+86 \(number)"
    }
}
