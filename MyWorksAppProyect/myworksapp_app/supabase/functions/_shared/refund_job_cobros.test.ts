import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { isHeldCobro } from "./refund_job_cobros.ts";

describe("cobros retenidos de un trabajo", () => {
  it("devuelve principal, orden de cambio y horas extra todavía retenidos", () => {
    assert.equal(isHeldCobro("retenido"), true);
    assert.equal(isHeldCobro("autorizado"), true);
    assert.equal(isHeldCobro("pendiente"), true);
    assert.equal(isHeldCobro("liberado"), false);
    assert.equal(isHeldCobro("reembolsado"), false);
    assert.equal(isHeldCobro(null), false);
  });
});
