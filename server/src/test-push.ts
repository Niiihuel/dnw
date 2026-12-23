// Fase 0: manda avisos de prueba a los teléfonos. El código de cada uno se copia desde la app.
//
//   bun src/test-push.ts <código> [<código>]                         un aviso con sonido
//   bun src/test-push.ts --every 60 --times 48 <código> [<código>]   uno en silencio por hora, dos días
//
// Cada aviso puede gastar dos actualizaciones del widget, y iOS da entre 40 y 70 por día: más de uno por hora
// mediría el cupo y no la demora.
import { parseArgs } from "node:util";
import { apns, type Push } from "./apns.ts";
import { env } from "./env.ts";

/** El código es el token de avisos y, si el widget está puesto, un punto y el token de widgets. */
export const isCode = (text: string) => /^[0-9a-f]+(\.[0-9a-f]+)?$/i.test(text);

export function pushes(code: string, sentAt: number, quiet: boolean): Push[] {
  const [alert, widget] = code.split(".") as [string, string?];
  const result: Push[] = [
    {
      token: alert,
      type: "alert",
      collapseId: quiet ? "prueba" : undefined,
      payload: {
        aps: {
          // La extensión de notificaciones cambia este texto por lo que tardó. Si se lee tal cual, no corrió.
          alert: { title: "Aviso de prueba", body: "Llegó, pero la extensión de notificaciones no corrió." },
          "mutable-content": 1,
          ...(quiet ? { "interruption-level": "passive" } : { sound: "default" }),
        },
        sentAt,
      },
    },
  ];
  if (widget) result.push({ token: widget, type: "widgets", payload: { aps: { "content-changed": true } } });
  return result;
}

if (import.meta.main) {
  const { values, positionals: codes } = parseArgs({
    allowPositionals: true,
    options: { every: { type: "string", default: "0" }, times: { type: "string", default: "1" } },
  });
  const every = Number(values.every);
  const times = Number(values.times);
  if (!codes.length || !(every >= 0) || !(times >= 1) || (times > 1 && every === 0)) {
    console.error("Uso: bun src/test-push.ts [--every <minutos> --times <veces>] <código> [<código>]");
    process.exit(2);
  }
  for (const code of codes.filter((code) => !isCode(code))) {
    console.error(`Este código no es válido, copialo entero desde la app: ${code}`);
    process.exit(2);
  }

  const send = apns({
    key: Buffer.from(env("APNS_KEY_BASE64"), "base64").toString(),
    keyId: env("APNS_KEY_ID"),
    teamId: env("APNS_TEAM_ID"),
    bundleId: env("APP_BUNDLE_ID"),
  });

  let failures = 0;
  for (let round = 1; round <= times; round++) {
    const sentAt = Date.now();
    await Promise.all(
      codes.flatMap((code, phone) =>
        pushes(code, sentAt, times > 1).map(async (push) => {
          // Un corte de internet no termina la medición: se anota y se sigue con el próximo.
          const result = await send(push).catch((error: Error) => ({ ok: false as const, status: 0, reason: error.message }));
          if (!result.ok) failures++;
          const outcome = result.ok ? "aceptado por Apple" : `RECHAZADO ${result.status} ${result.reason}`;
          console.log(`${new Date(sentAt).toISOString()}  ${round}/${times}  teléfono ${phone + 1}  ${push.type}  ${outcome}`);
        }),
      ),
    );
    if (round < times) await Bun.sleep(every * 60_000);
  }
  process.exit(failures ? 1 : 0);
}
