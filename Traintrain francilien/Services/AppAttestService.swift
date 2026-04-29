import Foundation
import CryptoKit
#if canImport(DeviceCheck)
import DeviceCheck
#endif

/// Gere l'authentification App Attest vers le backend.
///
/// En DEBUG (simulateur), utilise le dev bypass du backend.
/// En RELEASE (device reel), utilise DCAppAttestService pour prouver
/// que la requete vient d'une vraie app iOS.
actor AppAttestService {

    static let shared = AppAttestService()

    private var keyId: String?
    private var sessionToken: String?
    private var tokenExpiry: Date?

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        return URLSession(configuration: cfg)
    }()

    // MARK: - API publique

    /// Retourne un token Bearer valide, en le renouvelant si necessaire.
    func validToken() async throws -> String {
        if let token = sessionToken, let expiry = tokenExpiry, Date() < expiry {
            return token
        }
        try await authenticate()
        guard let token = sessionToken else {
            throw AppAttestError.authenticationFailed("No token after authentication")
        }
        return token
    }

    /// Force le renouvellement du token au prochain appel.
    func invalidateToken() {
        sessionToken = nil
        tokenExpiry = nil
    }

    // MARK: - Authentification

    private func authenticate() async throws {
        #if DEBUG
        if !Constants.Backend.useAppAttest {
            try await devBypassAuth()
            return
        }
        #endif

        #if canImport(DeviceCheck)
        try await appAttestAuth()
        #else
        try await devBypassAuth()
        #endif
    }

    /// Dev bypass : le backend en mode development accepte n'importe quelle attestation.
    private func devBypassAuth() async throws {
        let body: [String: String] = [
            "keyId": "dev-device",
            "attestation": "",
            "challenge": "dev-challenge"
        ]
        let token = try await postVerify(body: body)
        self.sessionToken = token.jwt
        self.tokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
    }

    #if canImport(DeviceCheck)
    /// Authentification reelle via Apple App Attest.
    private func appAttestAuth() async throws {
        let attestService = DCAppAttestService.shared

        guard attestService.isSupported else {
            throw AppAttestError.notSupported
        }

        // 1. Generer ou recuperer la cle
        if keyId == nil {
            keyId = try await attestService.generateKey()
            // TODO: persister keyId en Keychain pour les sessions suivantes
        }

        guard let keyId else {
            throw AppAttestError.authenticationFailed("No key ID")
        }

        // 2. Demander un challenge au backend
        let challenge = try await fetchChallenge()

        // 3. Attester la cle avec le challenge
        let clientDataHash = Data(SHA256.hash(data: Data(challenge.utf8)))
        let attestation = try await attestService.attestKey(keyId, clientDataHash: clientDataHash)

        // 4. Envoyer au backend pour verification
        let body: [String: String] = [
            "keyId": keyId,
            "attestation": attestation.base64EncodedString(),
            "challenge": challenge
        ]
        let token = try await postVerify(body: body)
        self.sessionToken = token.jwt
        self.tokenExpiry = Date().addingTimeInterval(TimeInterval(token.expiresIn - 60))
    }
    #endif

    // MARK: - Appels backend

    private func fetchChallenge() async throws -> String {
        let url = URL(string: Constants.Backend.baseURL + Constants.Backend.attestPath + "/challenge")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw AppAttestError.authenticationFailed("Challenge request failed")
        }

        let decoded = try JSONDecoder().decode(ChallengeResponse.self, from: data)
        return decoded.nonce
    }

    private func postVerify(body: [String: String]) async throws -> TokenResponse {
        let url = URL(string: Constants.Backend.baseURL + Constants.Backend.attestPath + "/verify")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AppAttestError.authenticationFailed("Verify failed: \(body)")
        }

        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: - Modeles

    private struct ChallengeResponse: Decodable {
        let nonce: String
    }

    private struct TokenResponse: Decodable {
        let jwt: String
        let expiresIn: Int

        enum CodingKeys: String, CodingKey {
            case jwt
            case expiresIn = "expires_in"
        }
    }
}

// MARK: - Erreurs

enum AppAttestError: LocalizedError {
    case notSupported
    case authenticationFailed(String)

    var errorDescription: String? {
        switch self {
        case .notSupported:
            return "App Attest non supporte sur cet appareil."
        case .authenticationFailed(let detail):
            return "Authentification echouee : \(detail)"
        }
    }
}
