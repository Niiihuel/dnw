import type { SQL, TransactionSQL } from "bun";

export type Space = { space: string };

/** Abre una transacción que solo ve las filas de ese espacio: las políticas de la base hacen el filtro. */
export const within = <T>(database: SQL, { space }: Space, work: (tx: TransactionSQL) => Promise<T>) =>
  database.begin(async (tx) => {
    await tx`select set_config('app.space_id', ${space}, true)`;
    return work(tx);
  }) as Promise<T>;
