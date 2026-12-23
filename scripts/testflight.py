#!/usr/bin/env python3
"""Firma dnw y la sube a TestFlight. Corre en el Mac de GitHub Actions: .github/workflows/testflight.yml

  testflight.py check     crea en la cuenta de Apple lo que su API permite, y dice qué falta hacer a mano
  testflight.py release   además compila, firma y sube
"""

import base64
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import time
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
APP = "io.github.niiihuel.dnw"
GROUP = f"group.{APP}"
PUSH, GROUPS = "PUSH_NOTIFICATIONS", "APP_GROUPS"
# Las tres piezas que se firman, y las capacidades de cada una. Coinciden con ios/project.yml.
PIECES = {
    APP: [PUSH, GROUPS],
    f"{APP}.widgets": [PUSH, GROUPS],
    f"{APP}.notificationservice": [GROUPS],
}
SECRETS = ("APPLE_TEAM_ID", "IOS_DISTRIBUTION_P12_BASE64", "IOS_DISTRIBUTION_P12_PASSWORD",
           "APP_STORE_CONNECT_KEY_ID", "APP_STORE_CONNECT_ISSUER_ID", "APP_STORE_CONNECT_PRIVATE_KEY_BASE64")
# Los programas que se llaman desde acá no necesitan los secretos.
ENV = {name: value for name, value in os.environ.items() if name not in SECRETS}


def run(*command, show=False, **options):
    """Si falla, dice qué programa fue pero no con qué parámetros: pueden llevar contraseñas."""
    result = subprocess.run([str(part) for part in command], cwd=ROOT, env={**ENV, **options.pop("env", {})},
                            stdout=None if show else subprocess.PIPE, stderr=None if show else subprocess.STDOUT, **options)
    if result.returncode:
        raise SystemExit(f"✗ Falló {command[0]} {command[1]} (código {result.returncode}).")
    return result.stdout


def mask(*values):
    """Los registros de un repo público los ve cualquiera: GitHub tapa estos valores (el certificado lleva nombre y apellido)."""
    for value in values:
        print(f"::add-mask::{value}", flush=True)


# ───────────── API de App Store Connect ─────────────

def raw_signature(der):
    """openssl entrega la firma en DER; un JWT lleva r y s pegados, de 32 bytes cada uno."""
    numbers, at = b"", 2
    for _ in range(2):
        size = der[at + 1]
        numbers += int.from_bytes(der[at + 2:at + 2 + size], "big").to_bytes(32, "big")
        at += 2 + size
    return numbers


class Apple:
    """https://developer.apple.com/documentation/appstoreconnectapi"""

    def __init__(self, key, key_id, issuer):
        self.key, self.key_id, self.issuer = key, key_id, issuer

    def token(self):
        def encode(data):
            return base64.urlsafe_b64encode(data).rstrip(b"=")
        now = int(time.time())
        parts = ({"alg": "ES256", "kid": self.key_id, "typ": "JWT"},
                 {"iss": self.issuer, "iat": now - 5, "exp": now + 300, "aud": "appstoreconnect-v1"})
        unsigned = b".".join(encode(json.dumps(part).encode()) for part in parts)
        signature = run("openssl", "dgst", "-sha256", "-sign", self.key, input=unsigned)
        return (unsigned + b"." + encode(raw_signature(signature))).decode()

    def __call__(self, method, path, query=None, data=None):
        url = f"https://api.appstoreconnect.apple.com/v1/{path}" + (f"?{urlencode(query)}" if query else "")
        request = Request(url, method=method, data=json.dumps({"data": data}).encode() if data else None,
                          headers={"Authorization": f"Bearer {self.token()}", "Content-Type": "application/json"})
        try:
            with urlopen(request, timeout=60) as response:
                return json.loads(response.read() or b"{}").get("data")
        except HTTPError as error:
            body = error.read().decode(errors="replace")
            try:
                body = "; ".join(item.get("detail") or item["title"] for item in json.loads(body)["errors"])
            except (ValueError, KeyError):
                pass
            raise SystemExit(f"✗ Apple respondió {error.code} a {method} {path.split('/')[0]}: {body}") from error


def link(kind, id):
    return {"data": {"type": kind, "id": id}}


def register(apple):
    """Crea los identificadores y las capacidades que falten. Devuelve {identificador: su id en la API}."""
    ids = {}
    for identifier, capabilities in PIECES.items():
        found = apple("GET", "bundleIds", {"filter[identifier]": identifier, "limit": 200})
        # Comparación exacta, por si el filtro también trae los que empiezan igual.
        match = next((item for item in found if item["attributes"]["identifier"] == identifier), None)
        if not match:
            name = identifier.removeprefix("io.github.niiihuel.").replace(".", " ")
            match = apple("POST", "bundleIds", data={"type": "bundleIds", "attributes": {
                "identifier": identifier, "name": name, "platform": "IOS"}})
        ids[identifier] = match["id"]
        active = {item["attributes"]["capabilityType"] for item in apple("GET", f"bundleIds/{match['id']}/bundleIdCapabilities")}
        for capability in capabilities:
            if capability not in active:
                apple("POST", "bundleIdCapabilities", data={"type": "bundleIdCapabilities", "attributes": {
                    "capabilityType": capability}, "relationships": {"bundleId": link("bundleIds", match["id"])}})
    return ids


def certificate_id(apple, certificate):
    for item in apple("GET", "certificates", {"filter[certificateType]": "DISTRIBUTION,IOS_DISTRIBUTION", "limit": 200}):
        if base64.b64decode(item["attributes"]["certificateContent"]) == certificate:
            return item["id"]
    raise SystemExit("✗ El certificado del P12 no figura en la cuenta de Apple: puede estar vencido o ser de otro equipo.")


def profile_name(identifier):
    return f"dnw CI {identifier}"


def new_profile(apple, identifier, bundle, certificate):
    """Un perfil recién hecho refleja las capacidades de hoy. Reemplaza al que dejó la corrida anterior."""
    name = profile_name(identifier)
    for old in apple("GET", "profiles", {"filter[name]": name, "limit": 200}):
        if old["attributes"]["name"] == name:
            apple("DELETE", f"profiles/{old['id']}")
    made = apple("POST", "profiles", data={"type": "profiles", "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
                 "relationships": {"bundleId": link("bundleIds", bundle),
                                   "certificates": {"data": [{"type": "certificates", "id": certificate}]}}})
    return base64.b64decode(made["attributes"]["profileContent"])


def read_profile(content):
    """Un perfil es un plist envuelto en una firma: alcanza con la parte del medio."""
    return plistlib.loads(content[content.index(b"<?xml"):content.index(b"</plist>") + len(b"</plist>")])


def missing_from(identifier, profile):
    """Lo que hay que hacer a mano para que esta pieza funcione. La API no puede asignar un App Group."""
    allowed = profile["Entitlements"]
    if GROUP not in allowed.get("com.apple.security.application-groups", []):
        yield (f"Asigná el App Group {GROUP} a {identifier}: "
               "https://developer.apple.com/account/resources/identifiers/list → abrilo → App Groups → Configure")
    if PUSH in PIECES[identifier] and allowed.get("aps-environment") != "production":
        yield f"Activá Push Notifications en {identifier}: https://developer.apple.com/account/resources/identifiers/list"


# ───────────── Firma ─────────────

def import_certificate(folder, p12, password):
    """Guarda el certificado en un llavero propio. Devuelve (llavero, huella, contenido)."""
    keychain, secret = folder / "dnw.keychain-db", os.urandom(24).hex()
    run("security", "create-keychain", "-p", secret, keychain)
    run("security", "set-keychain-settings", "-lut", "21600", keychain)
    run("security", "unlock-keychain", "-p", secret, keychain)
    run("security", "import", p12, "-P", password, "-t", "cert", "-f", "pkcs12", "-k", keychain,
        "-T", "/usr/bin/codesign", "-T", "/usr/bin/security")
    run("security", "set-key-partition-list", "-S", "apple-tool:,apple:", "-s", "-k", secret, keychain)
    run("security", "list-keychains", "-d", "user", "-s", keychain, "login.keychain-db")
    identities = run("security", "find-identity", "-v", "-p", "codesigning", keychain).decode()
    found = re.findall(r'([0-9A-F]{40}) "((?:Apple|iPhone) Distribution: (.+?)(?: \(\w+\))?)"', identities)
    if len(found) != 1:
        raise SystemExit(f"✗ El P12 tiene que traer un solo certificado de distribución vigente, y trae {len(found)}.")
    mask(*found[0])
    pem = run("security", "find-certificate", "-a", "-p", keychain).decode()
    for block in re.findall(r"-----BEGIN CERTIFICATE-----(.+?)-----END", pem, re.S):
        content = base64.b64decode(block)
        if hashlib.sha1(content).hexdigest().upper() == found[0][0]:  # la huella con la que codesign nombra al certificado
            return keychain, found[0][0], content
    raise SystemExit("✗ No se pudo leer el certificado del P12.")


def release(folder, keychain, identity, profiles):
    installed = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    installed.mkdir(parents=True, exist_ok=True)
    for content in profiles.values():
        (installed / f"{read_profile(content)['UUID']}.mobileprovision").write_bytes(content)

    team = os.environ["APPLE_TEAM_ID"]
    build = f"{os.environ['GITHUB_RUN_NUMBER']}.{os.environ['GITHUB_RUN_ATTEMPT']}"
    archive, exported, options = folder / "DNW.xcarchive", folder / "export", folder / "ExportOptions.plist"
    print(f"Compilando y firmando la versión {build}…", flush=True)
    run("xcodebuild", "archive", "-quiet", "-project", "ios/DNW.xcodeproj", "-scheme", "DNW", "-destination", "generic/platform=iOS",
        "-archivePath", archive, f"DEVELOPMENT_TEAM={team}", f"CODE_SIGN_IDENTITY={identity}",
        f"OTHER_CODE_SIGN_FLAGS=--keychain {keychain}", f"CURRENT_PROJECT_VERSION={build}", f"DNW_SERVER={os.environ['DNW_SERVER']}", show=True)
    options.write_bytes(plistlib.dumps({
        "method": "app-store-connect", "destination": "export", "signingStyle": "manual", "teamID": team, "signingCertificate": identity,
        "provisioningProfiles": {identifier: profile_name(identifier) for identifier in profiles}, "manageAppVersionAndBuildNumber": False}))
    run("xcodebuild", "-exportArchive", "-quiet", "-archivePath", archive, "-exportOptionsPlist", options, "-exportPath", exported, show=True)
    print("Subiendo a App Store Connect…", flush=True)
    run("xcrun", "altool", "--upload-app", "-f", exported / "DNW.ipa", "-t", "ios", "--apiKey", os.environ["APP_STORE_CONNECT_KEY_ID"],
        "--apiIssuer", os.environ["APP_STORE_CONNECT_ISSUER_ID"], env={"API_PRIVATE_KEYS_DIR": str(folder)}, show=True)
    print(f"✓ Subida la versión {build}. Cuando Apple termine de procesarla, aparece sola en TestFlight.")


def main(action):
    if os.environ.get("GITHUB_ACTIONS") != "true":
        raise SystemExit("Este programa cambia el llavero del sistema: corre solo en GitHub Actions.")
    needed = SECRETS + (("DNW_SERVER",) if action == "release" else ())
    absent = [name for name in needed if not os.environ.get(name, "").strip()]
    if absent:
        raise SystemExit("✗ Faltan estos secretos en GitHub (Settings → Secrets and variables → Actions): " + ", ".join(absent))
    if action == "release" and not re.fullmatch(r"https://[^/\s]+", os.environ["DNW_SERVER"]):
        raise SystemExit("✗ DNW_SERVER tiene que ser la dirección https del servidor, sin barra al final.")
    folder = Path(os.environ["RUNNER_TEMP"])
    p12, key = folder / "certificate.p12", folder / f"AuthKey_{os.environ['APP_STORE_CONNECT_KEY_ID']}.p8"
    p12.write_bytes(base64.b64decode(os.environ["IOS_DISTRIBUTION_P12_BASE64"]))
    key.write_bytes(base64.b64decode(os.environ["APP_STORE_CONNECT_PRIVATE_KEY_BASE64"]))
    apple = Apple(key, os.environ["APP_STORE_CONNECT_KEY_ID"], os.environ["APP_STORE_CONNECT_ISSUER_ID"])

    keychain, identity, content = import_certificate(folder, p12, os.environ["IOS_DISTRIBUTION_P12_PASSWORD"])
    certificate = certificate_id(apple, content)
    print("✓ Certificado")
    bundles = register(apple)
    print("✓ Identificadores: " + ", ".join(bundles))
    profiles = {identifier: new_profile(apple, identifier, bundle, certificate) for identifier, bundle in bundles.items()}
    pending = [step for identifier, profile in profiles.items() for step in missing_from(identifier, read_profile(profile))]
    if not any(app["attributes"]["bundleId"] == APP for app in apple("GET", "apps", {"filter[bundleId]": APP})):
        pending.append(f"Creá la ficha de la app con el identificador {APP}: https://appstoreconnect.apple.com/apps → + → Nueva app")
    if pending:
        raise SystemExit("\n".join(["Falta hacer esto a mano, y después volver a correr:", *(f"  ✗ {step}" for step in pending)]))
    print("✓ Perfiles y ficha de la app")
    if action == "release":
        release(folder, keychain, identity, profiles)


if __name__ == "__main__":
    if sys.argv[1:] not in (["check"], ["release"]):
        raise SystemExit(__doc__)
    main(sys.argv[1])
