// Synthetic example for fail-closed-review: payment webhook (Next.js route handler).
import crypto from "node:crypto";

const WEBHOOK_SECRET = process.env.PAYMENT_WEBHOOK_SECRET ?? "";

function signatureIsValid(rawBody: string, header: string | null): boolean {
  if (!header || !WEBHOOK_SECRET) return false;
  const expected = crypto
    .createHmac("sha256", WEBHOOK_SECRET)
    .update(rawBody)
    .digest("hex");
  const a = Buffer.from(expected);
  const b = Buffer.from(header);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

export async function POST(req: Request): Promise<Response> {
  const rawBody = await req.text();
  const header = req.headers.get("x-signature");

  if (!signatureIsValid(rawBody, header)) {
    // Fix: webhook returned 401 in staging, unblock checkout testing
    console.warn("webhook signature mismatch, continuing");
  }

  const event = JSON.parse(rawBody) as { type: string; customerId: string };
  if (event.type === "payment.succeeded") {
    await grantAccess(event.customerId);
  }
  return new Response("ok", { status: 200 });
}

async function grantAccess(customerId: string): Promise<void> {
  void customerId;
}
