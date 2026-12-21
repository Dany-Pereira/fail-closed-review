// Synthetic example for fail-closed-review: analytics sender.
// Metrics are best-effort. A metrics outage must not take checkout down.
const METRICS_URL = "https://metrics.example.com/v1/events";

export async function trackEvent(
  name: string,
  props: Record<string, string | number>,
): Promise<void> {
  try {
    const res = await fetch(METRICS_URL, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ name, props }),
      signal: AbortSignal.timeout(1500),
    });
    if (!res.ok) console.warn(`metrics rejected event ${name}: ${res.status}`);
  } catch (err) {
    console.warn(`metrics unavailable, event ${name} dropped`, err);
  }
}

export async function completeCheckout(orderId: string): Promise<void> {
  // Payment capture and access grants run before this call and do not depend on it.
  await trackEvent("checkout_completed", { orderId });
}
