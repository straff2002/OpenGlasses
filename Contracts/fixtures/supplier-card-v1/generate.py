#!/usr/bin/env python3
"""Make the Plan NS P5 supplier-card fixtures (Contracts/fixtures/supplier-card-v1/).

Invented supplier, branches and sheet links only. The signing key is a fixture key derived from a
public label (seed = SHA-256(label)); it has no authority, and no app or service pins it. Ed25519
(RFC 8032) is deterministic, so running this again writes the same bytes.

    python3 -I Contracts/fixtures/supplier-card-v1/generate.py
"""
import base64
import hashlib
import json
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization

HERE = Path(__file__).resolve().parent
LABEL = "Avenkin public fixture supplier-card key v1"
KEY_ID = "og-fixture-card"
CARD_DOMAIN = b"openglasses.supplier-card.v1\n"
PROFILE_DOMAIN = b"openglasses.org-profile.v1\n"
CARD_ID = "northsidefixturecard234567"

key = Ed25519PrivateKey.from_private_bytes(hashlib.sha256(LABEL.encode()).digest())
public = key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def encode(value) -> bytes:
    # Sorted keys, no spaces, slashes unescaped: what `SupplierCardWire.encoder()` writes.
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def document(card: dict, domain: bytes = CARD_DOMAIN) -> bytes:
    payload = encode(card)
    signature = key.sign(domain + payload)
    return encode({"payload": base64.b64encode(payload).decode(), "signature": base64.b64encode(signature).decode()})


card = {
    "format": "openglasses.supplier-card",
    "version": 1,
    "keyId": KEY_ID,
    "cardId": CARD_ID,
    "name": "Northside Supply",
    "supplies": "Condenser fan motors and furnace parts",
    "branches": [
        {"name": "Eastgate", "address": "12 Fixture Road, Eastgate", "city": "Harbourton", "region": "Lakeland", "country": "CA"},
        {"name": "Westfield", "region": "Lakeland", "country": "CA", "tags": ["West"]},
        {"name": "Summit", "city": "Summit Falls", "region": "Prairie North", "country": "CA"},
    ],
    "sheets": [
        {"link": "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsideLakeland01/edit#gid=42",
         "branches": ["Eastgate", "Westfield"]},
        {"link": "https://docs.google.com/spreadsheets/d/1FixtureSheetNorthsidePrairie001/edit", "tab": "Stock",
         "branches": ["Summit"]},
    ],
    "columns": {"quantity": "On hand"},
    "issuedAt": 1800000000,
    "withdrawn": False,
}
withdrawn = {k: v for k, v in card.items()}
withdrawn.update({"sheets": [], "branches": [], "withdrawn": True, "issuedAt": 1800086400})
withdrawn.pop("columns")
withdrawn.pop("supplies")
stray = dict(card, comment="a field the contract doesn't have")

files = {
    "fixture-key.json": encode({"keyId": KEY_ID, "label": LABEL, "publicKey": base64.b64encode(public).decode(),
                                "note": "Fixture key: seed = SHA-256(label). No authority; nothing pins it."}),
    "card-v1.json": document(card),
    "card-withdrawn-v1.json": document(withdrawn),
    # Negative: the same card signed under the profile domain must not verify as a card.
    "card-profile-domain-v1.json": document(card, PROFILE_DOMAIN),
    # Negative: a signed card with a field the contract doesn't have is malformed.
    "card-unknown-field-v1.json": document(stray),
}
for name, data in files.items():
    (HERE / name).write_bytes(data + b"\n")
print("\n".join(sorted(files)))
