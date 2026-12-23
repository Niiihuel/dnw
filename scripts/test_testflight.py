"""python3 -m unittest discover -s scripts"""

import plistlib
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import testflight
from testflight import APP, GROUP, PIECES, ROOT


def der(*numbers):
    """La firma como la entrega openssl: enteros con signo, sin ceros de más."""
    parts = b"".join(b"\x02" + bytes([len(raw)]) + raw for raw in (n.to_bytes(n.bit_length() // 8 + 1, "big") for n in numbers))
    return b"\x30" + bytes([len(parts)]) + parts


class FakeApple:
    """Contesta como la API y anota lo que se le pide crear o borrar."""

    def __init__(self, bundles=(), capabilities=(), profiles=()):
        self.bundles, self.capabilities, self.profiles, self.changes = list(bundles), list(capabilities), list(profiles), []

    def __call__(self, method, path, query=None, data=None):
        if method == "GET":
            if path == "bundleIds":  # el filtro trae también los que empiezan igual
                return [{"id": f"id:{name}", "attributes": {"identifier": name}} for name in self.bundles if name.startswith(query["filter[identifier]"])]
            if path == "profiles":
                return [{"id": f"id:{name}", "attributes": {"name": name}} for name in self.profiles if name.startswith(query["filter[name]"])]
            return [{"attributes": {"capabilityType": name}} for name in self.capabilities]
        self.changes.append((method, path if method == "DELETE" else data["attributes"]))
        if method == "POST" and path == "profiles":
            return {"attributes": {"profileContent": "aG9sYQ=="}}
        return {"id": f"id:{data['attributes'].get('identifier')}"} if data else None


class Signature(unittest.TestCase):
    def test_short_and_long_numbers_take_32_bytes(self):
        for r, s in ((1, 2**255), (2**256 - 1, 0x80), (2**247, 2**248)):
            self.assertEqual(testflight.raw_signature(der(r, s)), r.to_bytes(32, "big") + s.to_bytes(32, "big"))

    def test_openssl_accepts_the_token(self):
        with tempfile.TemporaryDirectory() as name:
            key, public, signature = (Path(name) / file for file in ("key.pem", "public.pem", "signature"))
            subprocess.run(["openssl", "ecparam", "-genkey", "-name", "prime256v1", "-noout", "-out", key], check=True, capture_output=True)
            subprocess.run(["openssl", "ec", "-in", key, "-pubout", "-out", public], check=True, capture_output=True)
            for _ in range(20):
                unsigned, _, mark = testflight.Apple(key, "KEY", "ISSUER").token().rpartition(".")
                raw = testflight.base64.urlsafe_b64decode(mark + "=" * (-len(mark) % 4))
                signature.write_bytes(der(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big")))
                subprocess.run(["openssl", "dgst", "-sha256", "-verify", public, "-signature", signature],
                               input=unsigned.encode(), check=True, capture_output=True)


class Account(unittest.TestCase):
    def test_creates_only_what_is_missing(self):
        apple = FakeApple(bundles=[f"{APP}.widgets"], capabilities=[testflight.PUSH])
        self.assertEqual(testflight.register(apple), {identifier: f"id:{identifier}" for identifier in PIECES})
        self.assertEqual([change[1]["identifier"] for change in apple.changes if "identifier" in change[1]], [APP, f"{APP}.notificationservice"])
        self.assertEqual([change[1]["capabilityType"] for change in apple.changes if "capabilityType" in change[1]], [testflight.GROUPS] * 3)

    def test_replaces_only_its_own_profile(self):
        mine, similar = testflight.profile_name(APP), testflight.profile_name(f"{APP}.widgets")
        apple = FakeApple(profiles=[mine, similar])
        self.assertEqual(testflight.new_profile(apple, APP, "bundle", "certificate"), b"hola")
        self.assertEqual([change for change in apple.changes if change[0] == "DELETE"], [("DELETE", f"profiles/id:{mine}")])


class Profiles(unittest.TestCase):
    def steps(self, identifier, **entitlements):
        signed = b"\x30\x82firma" + plistlib.dumps({"UUID": "x", "Entitlements": entitlements}) + b"mas firma"
        return list(testflight.missing_from(identifier, testflight.read_profile(signed)))

    def test_says_what_is_missing(self):
        complete = {"com.apple.security.application-groups": [GROUP], "aps-environment": "production"}
        for identifier in PIECES:
            self.assertEqual(self.steps(identifier, **complete), [])
            self.assertIn(f"{GROUP} a {identifier}:", self.steps(identifier, **{**complete, "com.apple.security.application-groups": []})[0])
        self.assertEqual(len(self.steps(APP)), 2)
        self.assertIn("Push", self.steps(APP, **{**complete, "aps-environment": "development"})[0])
        self.assertEqual(self.steps(f"{APP}.notificationservice", **{"com.apple.security.application-groups": [GROUP]}), [])


class SameNamesEverywhere(unittest.TestCase):
    """Un nombre distinto en alguno de estos archivos no rompe la compilación: deja la app sin App Group o sin firma."""

    def test_project_and_code_agree(self):
        project = (ROOT / "ios/project.yml").read_text()
        self.assertEqual(re.findall(r"\{ id: ([\w.]+),", project), list(PIECES))
        self.assertIn(f"application-groups: [{GROUP}]", project)
        self.assertIn(testflight.profile_name("${id}"), project)
        self.assertIn(f'"{GROUP}"', (ROOT / "ios/Packages/CoreKit/Sources/CoreKit/AppGroup.swift").read_text())
        self.assertIn(f"APP_BUNDLE_ID: {APP}\n", (ROOT / "docker-compose.yml").read_text())


if __name__ == "__main__":
    unittest.main()
