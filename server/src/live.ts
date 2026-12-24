import type { Space } from "./database.ts";

type Who = Space & { user: string };
type Line = { id: string; send(data: string | Buffer): unknown; close(): unknown };

// Entrar y salir varias veces seguidas, o perder la conexión, no vuelve a avisar.
const INVITE_EVERY = 5 * 60_000;

/**
 * Quiénes tienen abierto el lienzo compartido. Lo que manda un teléfono pasa al otro y no se guarda en ningún lado.
 * Viaja cifrado, así que acá tampoco se puede leer.
 */
export class Live {
  #spaces = new Map<string, Map<string, Line>>();
  #invited = new Map<string, number>();

  enter({ space, user }: Who, line: Line) {
    const people = this.#spaces.get(space) ?? new Map<string, Line>();
    this.#spaces.set(space, people);
    const old = people.get(user);
    people.set(user, line);
    // Si se cortó la red, la anterior puede quedar colgada un rato.
    old?.close();
  }

  leave({ space, user }: Who, line: Line) {
    const people = this.#spaces.get(space);
    if (people?.get(user)?.id !== line.id) return;
    people.delete(user);
    if (!people.size) this.#spaces.delete(space);
  }

  /** Si hay que avisarle a la otra persona que la esperan. */
  shouldInvite({ space, user }: Who, now = Date.now()) {
    if (this.#spaces.get(space)?.size !== 1 || now - (this.#invited.get(user) ?? 0) < INVITE_EVERY) return false;
    this.#invited.set(user, now);
    return true;
  }

  pass({ space, user }: Who, message: Buffer) {
    for (const [other, line] of this.#spaces.get(space) ?? []) if (other !== user) line.send(message);
  }

  /** Les dice en qué lienzo están y si están los dos. Con cada una de estas, los teléfonos se mandan todo de nuevo. */
  tell({ space }: Space, canvas: string) {
    const people = this.#spaces.get(space);
    for (const line of people?.values() ?? []) line.send(JSON.stringify({ canvas, partner: people!.size === 2 }));
  }

  /** La sesión de ese teléfono ya no vale. */
  close({ space, user }: Who) {
    this.#spaces.get(space)?.get(user)?.close();
  }
}
