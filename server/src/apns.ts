// Push directo a Apple por HTTP/2, con clave .p8.
// https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns

export type Push = {
  token: string;
  /** "alert" es una notificación normal; "widgets" le pide a iOS que actualice los widgets. */
  type: "alert" | "widgets";
  payload: object;
  /** Un aviso nuevo con el mismo valor reemplaza al anterior en la pantalla. */
  collapseId?: string;
  /** Si el teléfono está apagado, Apple lo intenta hasta este momento (milisegundos). */
  expiresAt?: number;
};

export type Result = { ok: true } | { ok: false; status: number; reason: string };

type Options = {
  /** Contenido del archivo AuthKey_XXXXXXXXXX.p8. */
  key: string;
  keyId: string;
  teamId: string;
  bundleId: string;
  host?: string;
  tls?: Bun.TLSOptions;
};

// Apple acepta cada token durante una hora y pide no renovarlo antes de los 20 minutos.
const TOKEN_LIFE = 50 * 60;

const base64url = (data: string | ArrayBuffer) =>
  (typeof data === "string" ? Buffer.from(data) : Buffer.from(data)).toString("base64url");

export function apns({ key, keyId, teamId, bundleId, host = "https://api.push.apple.com", tls }: Options) {
  const signingKey = crypto.subtle.importKey(
    "pkcs8",
    Buffer.from(key.replace(/-----[A-Z ]+-----|\s/g, ""), "base64"),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );

  async function sign(issuedAt: number) {
    const unsigned = [{ alg: "ES256", kid: keyId }, { iss: teamId, iat: issuedAt }]
      .map((part) => base64url(JSON.stringify(part)))
      .join(".");
    const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, await signingKey, Buffer.from(unsigned));
    return `${unsigned}.${base64url(signature)}`;
  }

  // Se guarda la promesa y no el texto: así, varios envíos a la vez comparten el mismo token.
  let issuedAt = 0;
  let current: Promise<string>;
  function bearer() {
    const now = Math.floor(Date.now() / 1000);
    if (now - issuedAt >= TOKEN_LIFE) {
      issuedAt = now;
      current = sign(now);
    }
    return current;
  }

  return async function send({ token, type, payload, collapseId, expiresAt }: Push): Promise<Result> {
    const response = await fetch(`${host}/3/device/${token}`, {
      method: "POST",
      protocol: "http2",
      tls,
      headers: {
        authorization: `bearer ${await bearer()}`,
        "apns-push-type": type,
        "apns-topic": type === "widgets" ? `${bundleId}.push-type.widgets` : bundleId,
        ...(collapseId && { "apns-collapse-id": collapseId }),
        ...(expiresAt && { "apns-expiration": String(Math.floor(expiresAt / 1000)) }),
      },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(15_000),
    });
    if (response.ok) return { ok: true };
    const { reason } = (await response.json()) as { reason: string };
    return { ok: false, status: response.status, reason };
  };
}
