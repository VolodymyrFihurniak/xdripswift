#!/usr/bin/env python3
"""Reference values for xDrip Tests/FoodPhotoChatGPTTests.swift (Sign in with ChatGPT for the food photo).

Everything the Swift tests expect is computed here, never guessed:
  * the PKCE challenge of RFC 7636 appendix B (a published vector),
  * the percent-encoded authorize URL (urllib.parse.quote with safe='' keeps exactly the unreserved set the Swift code keeps),
  * an RS256 JWT signed with a throw-away 2048-bit RSA key: the key's modulus and exponent, the DER of its PKCS#1 public key
    and the token (PKCS#1 v1.5 signatures are deterministic, so the constants below stay valid).

Usage:
  python3 tools/food_photo_chatgpt_reference.py            print the vectors and check them (needs `cryptography`)
  python3 tools/food_photo_chatgpt_reference.py --generate make a new throw-away key and token and print them
"""
import base64
import hashlib
import json
import sys
from urllib.parse import quote


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def unb64url(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def pkce_challenge(verifier: str) -> str:
    return b64url(hashlib.sha256(verifier.encode()).digest())


SCOPES = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
RESOURCE = "https://api.openai.com/v1"


def authorize_url(client_id, registration, agent_name, host_id, redirect, state, nonce, challenge):
    items = [
        ("response_type", "code"),
        ("client_id", client_id),
        ("redirect_uri", redirect),
        ("scope", SCOPES),
        ("resource", RESOURCE),
        ("state", state),
        ("nonce", nonce),
        ("code_challenge", challenge),
        ("code_challenge_method", "S256"),
        ("ext_agent_host_id", host_id),
    ]
    if registration:
        items.append(("agent_name_hint", agent_name))
    return "https://auth.openai.com/api/accounts/authorize?" + "&".join(k + "=" + quote(v, safe="") for k, v in items)


# --- an RS256 token signed by a throw-away key ------------------------------------------------------------------------
KEY_ID = "test-key-1"
CLAIMS = {
    "iss": "https://auth.openai.com",
    "aud": ["client-abc"],
    "sub": "user-123",
    "email": "person@example.com",
    "nonce": "nonce-456",
    "iat": 1700000000,
    "exp": 4102444800,
}

# Filled by --generate; kept here so that the Swift tests and this file agree.
MODULUS_B64URL = 'xcDuuFWaZBZ_Bol8PKNptSjeBUN74neASsx74iwY0BwdkN7PX99BHLnBOZb0oKVA3aN6nMa5q7azylzFiAHesLmD6A5KyjLTjNs7zXMugXoQ6EFcKOfh2lE9-2IT6d3IxlxNkIAKVoPgydZe45k28Y-sNIIMby5G_PVXv_wte-sfvwFeOoOr18MJFHnFvsG50HA6_nsd_6nlfZ2errS0m1kldoDCNWL1akytDQ1PY0UXj-AIrIsUa5YNmYglDv1KpYPgU1hd87NN2Y8ZQc6RnhbvdPsqjUceUglycI1v0h12-Y0TQv1l01RThmlrs_xkbD2nYsnqcWlrbL73k8nrkw'
EXPONENT_B64URL = 'AQAB'
TOKEN = 'eyJhbGciOiJSUzI1NiIsImtpZCI6InRlc3Qta2V5LTEiLCJ0eXAiOiJKV1QifQ.eyJpc3MiOiJodHRwczovL2F1dGgub3BlbmFpLmNvbSIsImF1ZCI6WyJjbGllbnQtYWJjIl0sInN1YiI6InVzZXItMTIzIiwiZW1haWwiOiJwZXJzb25AZXhhbXBsZS5jb20iLCJub25jZSI6Im5vbmNlLTQ1NiIsImlhdCI6MTcwMDAwMDAwMCwiZXhwIjo0MTAyNDQ0ODAwfQ.tvxyzTWKAo-DbnW83Prq_cZXgRa7R-GTXqabIv3FvfgdUWyw2ksCJLTRm_4UNbmOEJ5jzs99NP0kdWFekTgeBUTcUcGiEFewG9ILZ2U640RKiVFdaa-ywnaSOHiTUGG6f8W_KVgyXvRXAKFOJrsHEvukiyk2qcF0m-auHHVsJhxJy_6ohe6urtEPKvS2_rSKyVEBaJ_B8Hd6siiuZV9COl_8eag08y10zEN1xTx2lW2j3-X1kcR85A2A50YhlPGqxutq8HJfhyyU1ei8RgvM1LdV15BWdDwBN6R1z1ZooX2n3S8Dh2yLNgU-e_4-CtQFW4zbPHkGH_T1qaePsuHbYA'


def make_token(private_key):
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import padding

    header = {"alg": "RS256", "kid": KEY_ID, "typ": "JWT"}
    signing_input = b64url(json.dumps(header, separators=(",", ":")).encode()) + "." + b64url(json.dumps(CLAIMS, separators=(",", ":")).encode())
    signature = private_key.sign(signing_input.encode(), padding.PKCS1v15(), hashes.SHA256())
    return signing_input + "." + b64url(signature)


def public_parts(public_key):
    from cryptography.hazmat.primitives import serialization

    numbers = public_key.public_numbers()
    length = lambda value: (value.bit_length() + 7) // 8
    der = public_key.public_bytes(serialization.Encoding.DER, serialization.PublicFormat.PKCS1)
    return b64url(numbers.n.to_bytes(length(numbers.n), "big")), b64url(numbers.e.to_bytes(length(numbers.e), "big")), der


def generate():
    from cryptography.hazmat.primitives.asymmetric import rsa

    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    n, e, der = public_parts(private_key.public_key())
    print("MODULUS_B64URL =", repr(n))
    print("EXPONENT_B64URL =", repr(e))
    print("TOKEN =", repr(make_token(private_key)))
    print("DER_B64 =", repr(base64.b64encode(der).decode()))


def verify():
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import padding, rsa

    n = int.from_bytes(unb64url(MODULUS_B64URL), "big")
    e = int.from_bytes(unb64url(EXPONENT_B64URL), "big")
    public_key = rsa.RSAPublicNumbers(e, n).public_key()
    signing_input, signature = TOKEN.rsplit(".", 1)
    public_key.verify(unb64url(signature), signing_input.encode(), padding.PKCS1v15(), hashes.SHA256())
    print("token signature verifies with the modulus and exponent")
    print("DER_B64 =", base64.b64encode(public_parts(public_key)[2]).decode())


def main():
    if "--generate" in sys.argv:
        generate()
        return
    verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    challenge = pkce_challenge(verifier)
    assert challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", challenge  # RFC 7636 appendix B
    print("pkce challenge", challenge)
    print(authorize_url("dynamic_agent_client", True, "xDrip4iOS", "urn:uuid:7c1f2b0e-3a4d-4c55-9a60-1d2e3f4a5b6c",
                        "http://127.0.0.1:1455/auth/callback", "state-123", "nonce-456", challenge))
    print(authorize_url("client-abc", False, "xDrip4iOS", "urn:uuid:7c1f2b0e-3a4d-4c55-9a60-1d2e3f4a5b6c",
                        "http://127.0.0.1:54321/auth/callback", "state-123", "nonce-456", challenge))
    if TOKEN:
        verify()


if __name__ == "__main__":
    main()
