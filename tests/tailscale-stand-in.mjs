#!/usr/bin/env node
// Answers the few tailscale commands the install sheet uses, and forwards https the way Tailscale Serve does. For tests only.
import fs from "node:fs"; import http from "node:http"; import https from "node:https"; import { spawn } from "node:child_process";
const dir = process.env.STANDIN, f = (n) => `${dir}/${n}`, has = (n) => fs.existsSync(f(n)), a = process.argv.slice(2);
if (a[0] === "forward") {
  https.createServer({ key: fs.readFileSync(f("key.pem")), cert: fs.readFileSync(f("cert.pem")) }, (q, s) => {
    const r = http.request({ host: "127.0.0.1", port: 8787, method: q.method, path: q.url, headers: { ...q.headers, "x-forwarded-proto": "https", "x-forwarded-for": "100.64.0.9", "x-forwarded-host": q.headers.host } }, (x) => { s.writeHead(x.statusCode, x.headers); x.pipe(s); });
    r.on("error", () => { s.writeHead(502); s.end(); }); q.pipe(r);
  }).listen(8443, "127.0.0.1");
} else if (a.join(" ") === "status --json") console.log(JSON.stringify({ BackendState: has("state") ? "NeedsLogin" : "Running", Self: { ID: "1", DNSName: "unraid.test.ts.net.", TailscaleIPs: ["100.64.0.1"] }, CertDomains: has("https") ? null : ["unraid.test.ts.net"] }, null, 2));
else if (a.join(" ") === "serve status") console.log(has("pid") ? "https://unraid.test.ts.net:8443 (tailnet only)\n|-- / proxy http://127.0.0.1:8787" : "No serve config");
else if (a.join(" ") === "serve --bg --https=8443 http://127.0.0.1:8787") { const p = spawn(process.execPath, [process.argv[1], "forward"], { detached: true, stdio: "ignore" }); p.unref(); fs.writeFileSync(f("pid"), String(p.pid)); }
else if (a.join(" ") === "serve --https=8443 off") { process.kill(+fs.readFileSync(f("pid"), "utf8")); fs.rmSync(f("pid")); }
else { console.error(`the stand-in does not know: tailscale ${a.join(" ")}`); process.exit(1); }
