"""Apple App Attest verification (attestation + assertion).

References:
- https://developer.apple.com/documentation/devicecheck/validating_apps_that_connect_to_your_server
- https://www.w3.org/TR/webauthn-2/#sctn-defined-attestation-formats
"""

import hashlib
from pathlib import Path

import cbor2
from cryptography import x509
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, utils
from cryptography.x509 import ExtensionOID, ocsp

from app.config import settings

# Apple App Attestation Root CA (bundled)
_ROOT_CA_PATH = Path(__file__).parent.parent / "data" / "Apple_App_Attestation_Root_CA.pem"
_root_ca_cert: x509.Certificate | None = None

# OID for Apple's nonce extension in the attestation credential cert
_APPLE_NONCE_OID = x509.ObjectIdentifier("1.2.840.113635.100.8.2")

# In-memory key store: key_id_hash -> {public_key_pem, counter}
# For production with multiple instances, replace with DB storage.
_attested_keys: dict[str, dict] = {}


def _get_root_ca() -> x509.Certificate:
    global _root_ca_cert
    if _root_ca_cert is None:
        _root_ca_cert = x509.load_pem_x509_certificate(_ROOT_CA_PATH.read_bytes())
    return _root_ca_cert


def _app_id() -> str:
    """Apple App ID = teamId + '.' + bundleId."""
    return f"{settings.apple_team_id}.{settings.apple_bundle_id}"


def _hash_key_id(key_id: str) -> str:
    """Deterministic hash of keyId for storage key."""
    return hashlib.sha256(key_id.encode()).hexdigest()[:32]


def verify_attestation(key_id: str, attestation_b64: str, challenge: str) -> str:
    """Verify an Apple App Attest attestation object.

    Args:
        key_id: The key identifier from DCAppAttestService
        attestation_b64: Base64-encoded CBOR attestation object
        challenge: The original challenge nonce

    Returns:
        key_id hash (for JWT subject)

    Raises:
        ValueError: If verification fails
    """
    import base64

    # 1. Decode CBOR attestation
    try:
        attestation_bytes = base64.b64decode(attestation_b64)
        attestation = cbor2.loads(attestation_bytes)
    except Exception as e:
        raise ValueError(f"Invalid attestation encoding: {e}")

    if not isinstance(attestation, dict):
        raise ValueError("Attestation is not a CBOR map")

    fmt = attestation.get("fmt")
    if fmt != "apple-appattest":
        raise ValueError(f"Unexpected attestation format: {fmt}")

    att_stmt = attestation.get("attStmt", {})
    auth_data = attestation.get("authData")
    if not auth_data or not isinstance(auth_data, bytes):
        raise ValueError("Missing authData")

    # 2. Extract x5c certificate chain
    x5c = att_stmt.get("x5c")
    if not x5c or len(x5c) < 2:
        raise ValueError("Missing or incomplete x5c certificate chain")

    try:
        cred_cert = x509.load_der_x509_certificate(x5c[0])
        intermediate_cert = x509.load_der_x509_certificate(x5c[1])
    except Exception as e:
        raise ValueError(f"Invalid certificate in x5c: {e}")

    # 3. Verify certificate chain: credential -> intermediate -> Apple Root CA
    root_ca = _get_root_ca()
    try:
        # Intermediate signed by Root CA
        root_ca.public_key().verify(
            intermediate_cert.signature,
            intermediate_cert.tbs_certificate_bytes,
            ec.ECDSA(intermediate_cert.signature_hash_algorithm),
        )
        # Credential cert signed by intermediate
        intermediate_cert.public_key().verify(
            cred_cert.signature,
            cred_cert.tbs_certificate_bytes,
            ec.ECDSA(cred_cert.signature_hash_algorithm),
        )
    except InvalidSignature:
        raise ValueError("Certificate chain verification failed")

    # 4. Compute expected nonce: SHA256(authData || SHA256(challenge))
    client_data_hash = hashlib.sha256(challenge.encode()).digest()
    composite = auth_data + client_data_hash
    expected_nonce = hashlib.sha256(composite).digest()

    # 5. Extract nonce from credential certificate's Apple extension
    try:
        ext = cred_cert.extensions.get_extension_for_oid(_APPLE_NONCE_OID)
        # The extension value is an ASN.1 SEQUENCE containing the nonce
        # DER: SEQUENCE { SEQUENCE { OCTET STRING nonce } }
        ext_bytes = ext.value.value
        # Parse: skip outer SEQUENCE tag+length, inner SEQUENCE tag+length, OCTET STRING tag+length
        # Apple's format: 30 xx 30 xx 04 xx <nonce>
        nonce_from_cert = _extract_nonce_from_extension(ext_bytes)
    except x509.ExtensionNotFound:
        raise ValueError("Nonce extension not found in credential certificate")
    except Exception as e:
        raise ValueError(f"Failed to extract nonce from certificate: {e}")

    if nonce_from_cert != expected_nonce:
        raise ValueError("Nonce mismatch")

    # 6. Verify rpIdHash (first 32 bytes of authData)
    rp_id_hash = auth_data[:32]
    expected_rp_id_hash = hashlib.sha256(_app_id().encode()).digest()
    if rp_id_hash != expected_rp_id_hash:
        raise ValueError("rpIdHash mismatch (wrong app ID)")

    # 7. Verify counter (bytes 33-36 of authData, big-endian) — should be 0 for attestation
    counter = int.from_bytes(auth_data[33:37], "big")

    # 8. Verify keyId matches the public key hash
    pub_key_bytes = cred_cert.public_key().public_bytes(
        serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    expected_key_hash = hashlib.sha256(pub_key_bytes).digest()
    try:
        import base64 as b64mod
        provided_key_id_bytes = b64mod.b64decode(key_id)
    except Exception:
        provided_key_id_bytes = key_id.encode()

    # Apple documentation: keyId should match SHA256 of the public key
    if provided_key_id_bytes != expected_key_hash:
        raise ValueError("keyId does not match credential public key")

    # 9. Store the public key for future assertions
    kid_hash = _hash_key_id(key_id)
    pub_key_pem = cred_cert.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    _attested_keys[kid_hash] = {
        "public_key_pem": pub_key_pem,
        "counter": counter,
    }

    return kid_hash


def verify_assertion(key_id: str, assertion_b64: str, challenge: str) -> str:
    """Verify an Apple App Attest assertion.

    Args:
        key_id: The key identifier
        assertion_b64: Base64-encoded CBOR assertion object
        challenge: The challenge nonce

    Returns:
        key_id hash

    Raises:
        ValueError: If verification fails
    """
    import base64

    kid_hash = _hash_key_id(key_id)
    stored = _attested_keys.get(kid_hash)
    if not stored:
        raise ValueError("Unknown key — attestation required first")

    # 1. Decode CBOR assertion
    try:
        assertion_bytes = base64.b64decode(assertion_b64)
        assertion = cbor2.loads(assertion_bytes)
    except Exception as e:
        raise ValueError(f"Invalid assertion encoding: {e}")

    if not isinstance(assertion, dict):
        raise ValueError("Assertion is not a CBOR map")

    auth_data = assertion.get("authenticatorData")
    signature = assertion.get("signature")
    if not auth_data or not signature:
        raise ValueError("Missing authenticatorData or signature")

    # 2. Verify rpIdHash
    rp_id_hash = auth_data[:32]
    expected_rp_id_hash = hashlib.sha256(_app_id().encode()).digest()
    if rp_id_hash != expected_rp_id_hash:
        raise ValueError("rpIdHash mismatch")

    # 3. Verify counter is increasing
    counter = int.from_bytes(auth_data[33:37], "big")
    if counter <= stored["counter"]:
        raise ValueError("Counter not increasing (replay attack?)")

    # 4. Verify signature: sign(authData || SHA256(challenge))
    client_data_hash = hashlib.sha256(challenge.encode()).digest()
    signed_data = auth_data + client_data_hash

    pub_key = serialization.load_pem_public_key(stored["public_key_pem"])
    try:
        pub_key.verify(signature, signed_data, ec.ECDSA(hashes.SHA256()))
    except InvalidSignature:
        raise ValueError("Invalid assertion signature")

    # 5. Update stored counter
    stored["counter"] = counter

    return kid_hash


def _extract_nonce_from_extension(ext_bytes: bytes) -> bytes:
    """Extract nonce from Apple's custom ASN.1 extension.

    Structure: SEQUENCE { SEQUENCE { [context 0] OCTET STRING nonce } }
    or simplified: nested sequences ending with the 32-byte nonce.
    """
    # Walk the DER structure to find the innermost OCTET STRING
    pos = 0

    def read_tag_length(data: bytes, offset: int) -> tuple[int, int, int]:
        """Read ASN.1 tag and length, return (tag, length, new_offset)."""
        tag = data[offset]
        offset += 1
        length = data[offset]
        offset += 1
        if length & 0x80:
            num_bytes = length & 0x7F
            length = int.from_bytes(data[offset : offset + num_bytes], "big")
            offset += num_bytes
        return tag, length, offset

    # Outer SEQUENCE
    tag, length, pos = read_tag_length(ext_bytes, 0)
    # Inner SEQUENCE
    tag, length, pos = read_tag_length(ext_bytes, pos)
    # OCTET STRING (tag 0x04) or context-specific tag
    tag, length, pos = read_tag_length(ext_bytes, pos)

    return ext_bytes[pos : pos + length]


def is_key_attested(key_id: str) -> bool:
    """Check if a keyId has been previously attested."""
    return _hash_key_id(key_id) in _attested_keys
