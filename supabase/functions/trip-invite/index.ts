// Supabase Edge Function: the page behind a Plan together invite link
// (verify_jwt: false — opened by people who may have no account yet; the
// unguessable token is the key, and the page only shows a short preview).
//
// Served at https://voyza.xtremon.com/j/<token> through a Vercel rewrite to
// this function (?t=<token>), so the page's /brand and /fonts paths resolve
// on the website. Reached directly at the functions URL it still works,
// just without the website's styles.
//
// GET ?t={token} → who is asking, which trip, what joining allows, an
// "Open in VoyZa" button (voyza://join/<token>, or an Android intent that
// falls back to the Play Store) and the store buttons. OG tags make the
// link unfurl as "Plan Kyoto with Mia". A link that was turned off gets a
// plain "turned off" page.
//
// The preview comes from preview_trip_invite (granted to anon), called with
// the anon key: this function can read nothing a signed-out visitor
// couldn't.
//
// GET ?t={token}&format=json → the same preview as JSON, for the website's
// own /j/ page. Supabase serves HTML from functions as text/plain on its
// supabase.co address (checked live 2026-12-16: the /t/ rewrite shows raw
// code), so the browser page has to live on the website and read this.
// CORS: the website only.

import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_ANON_KEY")!,
);

const APPSTORE_URL = "https://apps.apple.com/app/id6758559163";
const PLAY_URL =
  "https://play.google.com/store/apps/details?id=com.superiordev.voyza";

const MONTHS = [
  "Jan", "Feb", "Mar", "Apr", "May", "Jun",
  "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

type Preview = {
  trip_name: string;
  permission: string;
  owner_first_name: string | null;
  country_code: string | null;
  start_date: string | null;
  end_date: string | null;
  dates_tbd: boolean;
  place_count: number;
  member_count: number;
};

function esc(s: string): string {
  return s.replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[
      c
    ] ?? c)
  );
}

/** "18–20 Dec · 3 days · 12 places", the same words the app uses. */
function facts(p: Preview): string {
  const parts: string[] = [];
  if (!p.dates_tbd && p.start_date && p.end_date) {
    const [sy, sm, sd] = p.start_date.split("-").map(Number);
    const [ey, em, ed] = p.end_date.split("-").map(Number);
    const days = Math.round(
      (Date.UTC(ey, em - 1, ed) - Date.UTC(sy, sm - 1, sd)) / 86400000,
    ) + 1;
    const range = sm === em && sy === ey
      ? (sd === ed ? `${sd} ${MONTHS[em - 1]}` : `${sd}–${ed} ${MONTHS[em - 1]}`)
      : `${sd} ${MONTHS[sm - 1]} – ${ed} ${MONTHS[em - 1]}`;
    parts.push(range, days === 1 ? "1 day" : `${days} days`);
  }
  const n = p.place_count ?? 0;
  parts.push(n === 1 ? "1 place" : `${n} places`);
  return parts.join(" · ");
}

const STORE_BUTTONS = `
      <div class="stores" id="stores">
        <a class="store-btn store-primary" id="ios-btn" href="${APPSTORE_URL}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"/></svg><span><span class="small">Download on the</span> <span class="big">App Store</span></span></a>
        <a class="store-btn store-secondary" id="android-btn" href="${PLAY_URL}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M22.018 13.298l-3.919 2.218-3.515-3.493 3.543-3.521 3.891 2.202a1.49 1.49 0 0 1 0 2.594zM1.337.924a1.486 1.486 0 0 0-.112.568v21.017c0 .217.045.419.124.6l11.155-11.087L1.337.924zm12.207 10.065l3.258-3.238L3.45.195a1.466 1.466 0 0 0-.946-.179l11.04 10.973zm0 2.067l-11 10.933c.298.036.612-.016.906-.183l13.324-7.54-3.23-3.21z"/></svg><span><span class="small">Get it on</span> <span class="big">Google Play</span></span></a>
      </div>`;

function page(opts: {
  title: string;
  ogTitle: string;
  ogDescription: string;
  body: string;
  script?: string;
  status?: number;
}): Response {
  const html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${esc(opts.title)}</title>
<meta property="og:title" content="${esc(opts.ogTitle)}">
<meta property="og:description" content="${esc(opts.ogDescription)}">
<meta property="og:type" content="website">
<link rel="preload" href="/fonts/gloock-latin.woff2" as="font" type="font/woff2" crossorigin>
<link rel="preload" href="/fonts/instrument-sans-latin.woff2" as="font" type="font/woff2" crossorigin>
<link rel="icon" href="/icon.png">
<link rel="stylesheet" href="/brand/card.css">
</head>
<body>
  <div class="card">
    <div class="header">
      <a class="brand" href="/"><img src="/brand/voyza-icon.png" alt="" width="32" height="32">VoyZa</a>
      <div class="route" aria-hidden="true">
        <span class="line"></span>
        <svg viewBox="0 0 24 30"><path d="M12 29s9-9.6 9-17A9 9 0 0 0 3 12c0 7.4 9 17 9 17z" fill="#E4553F"/><circle cx="12" cy="11.5" r="3.4" fill="#FBF6EC"/></svg>
      </div>
    </div>
    <div class="body">
${opts.body}
${STORE_BUTTONS}
    </div>
    <div class="footer"><a href="/">VoyZa · voyza.xtremon.com</a></div>
  </div>
${opts.script ?? ""}
</body>
</html>`;
  return new Response(html, {
    status: opts.status ?? 200,
    headers: {
      "content-type": "text/html; charset=utf-8",
      // Short: turning a link off should reach the page soon.
      "cache-control": "public, max-age=60",
    },
  });
}

const SITE_ORIGINS = new Set([
  "https://voyza.xtremon.com",
  "https://www.voyza.xtremon.com",
]);

function json(req: Request, body: unknown, status = 200): Response {
  const origin = req.headers.get("origin") ?? "";
  const headers: Record<string, string> = {
    "content-type": "application/json; charset=utf-8",
    "cache-control": "public, max-age=60",
    "vary": "origin",
  };
  if (SITE_ORIGINS.has(origin)) headers["access-control-allow-origin"] = origin;
  return new Response(JSON.stringify(body), { status, headers });
}

function turnedOff(): Response {
  return page({
    title: "Invite link turned off · VoyZa",
    ogTitle: "A trip invite on VoyZa",
    ogDescription: "This invite link was turned off. Ask for a new one.",
    status: 404,
    body: `
      <p class="kicker">Plan together</p>
      <h1>This invite link was turned off</h1>
      <p class="sub">Ask whoever sent it for a new one. Planning a trip of
        your own? VoyZa puts your places in the best order, day by day.</p>`,
  });
}

serve(async (req) => {
  try {
    const url = new URL(req.url);
    const token = (url.searchParams.get("t") ?? "").trim().toLowerCase();
    const asJson = url.searchParams.get("format") === "json";
    const off = () => (asJson ? json(req, { ok: false }, 404) : turnedOff());
    // Shape gate before touching the database.
    if (!/^[0-9a-f]{20}$/.test(token)) return off();

    const { data, error } = await supabase.rpc("preview_trip_invite", {
      p_token: token,
    });
    if (error) {
      console.error("trip-invite preview:", error.message);
      return off();
    }
    const p = (Array.isArray(data) ? data[0] : data) as Preview | undefined;
    if (!p || !p.trip_name) return off();

    const trip = p.trip_name.trim();
    const owner = (p.owner_first_name ?? "").trim();
    const canEdit = p.permission === "write";
    const factLine = facts(p);
    const others = Math.max(0, (p.member_count ?? 1) - 1);
    const role = canEdit
      ? "You can add places, drag stops and optimize the days."
      : "You can see the plan and every change to it.";
    const headline = owner
      ? `${owner} invited you to plan ${trip}`
      : `You're invited to plan ${trip}`;
    const ogTitle = owner
      ? `Plan ${trip} with ${owner} on VoyZa`
      : `Plan ${trip} together on VoyZa`;
    const buddies = others > 0
      ? (others === 1 ? "1 buddy already in" : `${others} buddies already in`)
      : "";

    if (asJson) {
      return json(req, {
        ok: true,
        headline,
        facts: factLine,
        buddies,
        role,
        can_edit: canEdit,
        og_title: ogTitle,
        open_url: `voyza://join/${token}`,
      });
    }

    const body = `
      <p class="kicker">Plan together</p>
      <h1>${esc(headline)}</h1>
      <p class="sub">${esc(factLine)}${
      others > 0
        ? ` · ${others === 1 ? "1 buddy" : `${others} buddies`} already in`
        : ""
    }</p>
      <p class="sub">${esc(role)} Everyone sees the same days and the same
        order, and changes show up live.</p>

      <a class="open-btn" id="open-btn" href="voyza://join/${token}">Open in VoyZa</a>
      <div class="hint" id="hint" role="status">Nothing happened? Install
        VoyZa below, then open this link again.</div>

      <div class="steps" id="steps">
        <p class="steps-title">New to VoyZa?</p>
        <ol>
          <li>Install the app below</li>
          <li>Come back and tap <b>Open in VoyZa</b></li>
          <li>Sign in with one tap, and you're on the trip</li>
        </ol>
      </div>`;

    const script = `<script>
(function () {
  var token = ${JSON.stringify(token)};
  var ua = navigator.userAgent || '';
  var isAndroid = /Android/i.test(ua);
  var isIOS = /iPhone|iPad|iPod/i.test(ua) ||
      (/Macintosh/i.test(ua) && navigator.maxTouchPoints > 1);
  var openBtn = document.getElementById('open-btn');
  var hint = document.getElementById('hint');
  if (isAndroid) {
    openBtn.href = 'intent://join/' + token +
      '#Intent;scheme=voyza;package=com.superiordev.voyza;' +
      'S.browser_fallback_url=' + encodeURIComponent(${JSON.stringify(PLAY_URL)}) + ';end';
    var stores = document.getElementById('stores');
    var ios = document.getElementById('ios-btn');
    var android = document.getElementById('android-btn');
    stores.insertBefore(android, ios);
    android.className = 'store-btn store-primary';
    ios.className = 'store-btn store-secondary';
  } else if (isIOS) {
    openBtn.addEventListener('click', function () {
      setTimeout(function () {
        if (document.visibilityState === 'visible') hint.classList.add('show');
      }, 1800);
    });
  } else {
    openBtn.style.display = 'none';
    document.getElementById('steps').querySelector('.steps-title').textContent =
      'Open this link on your phone';
  }
})();
</script>`;

    return page({
      title: `${headline} · VoyZa`,
      ogTitle,
      ogDescription: `${factLine}. ${role}`,
      body,
      script,
    });
  } catch (e) {
    console.error("trip-invite error:", e);
    return turnedOff();
  }
});
