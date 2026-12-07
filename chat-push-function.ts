// GN.SS Chat: "push" Edge Function (runs on Supabase, not in the browser).
// Paste this into Supabase > Edge Functions > Deploy a new function > Via Editor,
// name the function: push
// It needs two secrets (Edge Functions > Secrets): VAPID_PUBLIC_KEY and VAPID_PRIVATE_KEY.
// Turn OFF "Verify JWT" for this function (the database calls it without logging in).
//
// When someone sends a message, the database tells this function the message id.
// It sends a notification for:
//   - private messages -> the person who got the message
//   - Everyone chat     -> anyone whose first name is in the message ("hey cooper")
import { createClient } from "npm:@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

webpush.setVapidDetails(
  "https://gme-io.github.io/gn.ss/",
  Deno.env.get("VAPID_PUBLIC_KEY")!,
  Deno.env.get("VAPID_PRIVATE_KEY")!,
);
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

Deno.serve(async (req) => {
  const { id } = await req.json().catch(() => ({}));
  if (!Number.isInteger(id)) return new Response("bad id", { status: 400 });

  // Claim the message so it can only ever notify once.
  const { data: msg } = await db.from("messages").update({ notified: true })
    .eq("id", id).eq("notified", false).select().maybeSingle();
  if (!msg) return new Response("already done");

  const { data: people } = await db.from("profiles").select("id, username");
  const nameOf = (uid: string) => people?.find((p) => p.id === uid)?.username ?? "Someone";
  const firstName = (u: string) => u.split(" ")[0].toLowerCase();   // "Cooper S." -> "cooper"
  const sender = nameOf(msg.sender);

  let targets: string[], title: string, url: string, tag: string;
  if (msg.recipient) {
    targets = [msg.recipient];
    title = `${sender} messaged you`;
    url = `chat.html?c=${msg.sender}`;
    tag = `dm-${msg.sender}`;
  } else {
    const text = msg.body.toLowerCase();
    targets = (people ?? [])
      .filter((p) => p.id !== msg.sender && new RegExp(`\\b${firstName(p.username)}\\b`).test(text))
      .map((p) => p.id);
    title = `${sender} mentioned you`;
    url = "chat.html";
    tag = "everyone";
  }
  if (!targets.length) return new Response("no one to notify");

  const { data: subs } = await db.from("push_subscriptions").select("*").in("user_id", targets);
  const payload = JSON.stringify({ title, body: msg.body.slice(0, 140), url, tag });

  let sent = 0;
  await Promise.all((subs ?? []).map(async (s) => {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload);
      sent++;
    } catch (e) {
      // 404/410 = that browser turned notifications off or is gone; forget it.
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await db.from("push_subscriptions").delete().eq("endpoint", s.endpoint);
      else console.error("push failed", code, e);
    }
  }));
  return new Response(`sent ${sent}`);
});
