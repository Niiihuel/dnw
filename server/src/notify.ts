import type { SQL } from "bun";
import type { Push, Result } from "./apns.ts";
import { type Space, within } from "./database.ts";

/** Los textos están en ios/App/Localizable.xcstrings: el servidor no sabe quién es quién ni ve lo que se mandan. */
export type Notice = { key: "drawing" | "loved" | "joined" | "live"; drawing?: string };

const alert = ({ key, drawing }: Notice) => ({
  aps: {
    alert: { "title-loc-key": `push.${key}.title`, "loc-key": `push.${key}.body` },
    sound: "default",
    // La extensión de avisos le pone el nombre y el dibujo, que en el camino viajan cifrados.
    "mutable-content": 1,
  },
  key,
  drawing,
});

/** Le avisa a la otra persona. Nunca falla: lo que Apple no acepta queda anotado en el log. */
export function notifier(database: SQL, send: (push: Push) => Promise<Result>, waits = [1_000, 5_000, 30_000]) {
  async function deliver(from: Space, push: Push) {
    for (const wait of [...waits, undefined]) {
      const result = await send(push).catch((error: Error) => ({ ok: false as const, status: 0, reason: error.message }));
      if (result.ok) return;
      if (result.status === 410 || result.reason === "BadDeviceToken") {
        await within(database, from, (tx) => tx`delete from push_tokens where token = ${push.token}`);
        return;
      }
      const passing = result.status === 0 || result.status === 429 || result.status >= 500;
      if (!passing || wait === undefined) return console.error(`Aviso ${push.type} sin entregar:`, result.status, result.reason);
      await Bun.sleep(wait);
    }
  }

  return async (from: Space & { user: string }, notice: Notice) => {
    try {
      const tokens = await within(database, from, (tx) => tx`select kind, token from push_tokens p join devices d on d.id = p.device_id
        where d.user_id <> ${from.user}` as Promise<{ kind: Push["type"]; token: string }[]>);
      await Promise.all(tokens.map(({ kind, token }) => {
        if (kind === "alert") return deliver(from, {
          token, type: "alert", payload: alert(notice), collapseId: notice.drawing ? `${notice.key}-${notice.drawing}` : notice.key,
          // «Te esperan en el lienzo» no sirve si llega más tarde.
          ...(notice.key === "live" && { expiresAt: Date.now() + 5 * 60_000 }),
        });
        // iOS da pocas actualizaciones de widget por día: se gastan solo cuando cambia lo que muestra.
        if (notice.key === "drawing") return deliver(from, { token, type: "widgets", payload: { aps: { "content-changed": true } } });
      }));
    } catch (error) {
      console.error("No se pudo avisar:", error);
    }
  };
}
