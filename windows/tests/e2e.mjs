// Runs the real program on Windows through its real window. Started by .github/workflows/windows.yml.
import { spawn, execFileSync, spawnSync } from "node:child_process";
import { createServer } from "node:http";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";

const T = "C:\\t", EXE = "C:\\Program Files\\AppRoute\\AppRoute.exe", PROBE = "C:\\probe\\probe.exe";
const LINK = "C:\\ProgramData\\Microsoft\\Windows\\Start Menu\\Programs\\AppRoute.lnk";
const env = { ...process.env, WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: "--remote-debugging-port=9222 --remote-allow-origins=*" };
const sleep = ms => new Promise(r => setTimeout(r, ms));
const start = (exe, ...args) => spawn(exe, args, { env, detached: true, stdio: "ignore" });
const ps = script => { const r = spawnSync("powershell", ["-NoProfile", "-Command", script], { encoding: "utf8" }); return (r.stdout + r.stderr).trim(); };
mkdirSync(T + "\\shots", { recursive: true });

createServer((q, s) => {
  if (q.url === "/hold") return s.write("x");
  const f = path.join(T, "site", decodeURI(q.url));
  existsSync(f) ? s.end(readFileSync(f)) : s.writeHead(404).end();
}).listen(8099, "127.0.0.1");

async function cdp(target, method, params) {
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  try {
    return await new Promise((ok, bad) => {
      setTimeout(() => bad(new Error("no answer from the window")), 8000);
      ws.onopen = () => ws.send(JSON.stringify({ id: 1, method, params }));
      ws.onmessage = m => { const d = JSON.parse(m.data); if (d.id === 1) ok(d.result); };
      ws.onerror = () => bad(new Error("window closed"));
    });
  } finally { ws.close(); }
}
const targets = async () => { try { return (await (await fetch("http://127.0.0.1:9222/json")).json()).filter(t => t.type === "page"); } catch { return []; } };
async function js(code) {
  for (const t of await targets()) {
    const r = await cdp(t, "Runtime.evaluate", { expression: code, returnByValue: true }).catch(() => null);
    if (r && !r.exceptionDetails) return r.result.value;
  }
}
async function until(what, f, seconds = 40) {
  let last;
  for (const end = Date.now() + seconds * 1000; Date.now() < end; await sleep(500)) if ((last = await f())) return last;
  throw new Error("did not happen: " + what);
}
const title = text => until(`title "${text}"`, async () => (await js("document.querySelector('h1')?.textContent")) === text);
const click = text => until(`button "${text}"`, () => js(`(() => { const b = [...document.querySelectorAll("button")].find(b => b.textContent === ${JSON.stringify(text)} && !b.disabled); b?.click(); return !!b })()`));
const state = key => js(`state[${JSON.stringify(key)}]`);
async function shot(name) {
  for (const t of await targets()) {
    const r = await cdp(t, "Page.captureScreenshot", { format: "png" }).catch(() => null);
    if (r?.data) { writeFileSync(`${T}\\shots\\${name}.png`, Buffer.from(r.data, "base64")); break; }
  }
  ps(`Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $i=New-Object Drawing.Bitmap $b.Width,$b.Height; [Drawing.Graphics]::FromImage($i).CopyFromScreen(0,0,0,0,$i.Size); $i.Save('${T}\\shots\\${name}-desktop.png')`);
}
const online = (exe, seconds = 8) => spawnSync(exe, ["-s", "-m", String(seconds), "-o", "NUL", "https://github.com"]).status === 0;
const assert = (ok, text) => { if (!ok) throw new Error(text); };
const rules = () => Number(ps("@(Get-NetFirewallRule -DisplayName 'AppRoute *' -ErrorAction SilentlyContinue).Count"));
const CURL = "C:\\Windows\\System32\\curl.exe";
let tunnel;
const vpnOn = () => { tunnel = spawn(T + "\\vpn\\tunnel.exe", ["-d", T + "\\vpn"], { stdio: "ignore" }); };
const vpnOff = async () => { tunnel.kill(); await until("tunnel gone", () => !ps("(Get-NetAdapter -Name TestVPN -ErrorAction SilentlyContinue).Name")); };
// Answers the program's message box: 6 is Yes; closing means OK.
const answer = code => until("message box", () => ps(`Add-Type -Name U -Namespace W -MemberDefinition '[DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string c,string t); [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);'
$h=[W.U]::FindWindow('#32770','AppRoute'); if ($h -ne 0) { [void][W.U]::PostMessage($h,${code === 6 ? "0x111,6" : "0x10,0"},0); 'done' }`) === "done");

let failed = 0;
async function step(name, f) {
  try { await f(); console.log("ok    " + name); }
  catch (e) { failed++; console.log("FAIL  " + name + ": " + e.message); console.log("      " + JSON.stringify(await js("({...state, apps: state.apps?.length, running: 0, key: 0})"))); await shot("fail-" + failed); }
}

await step("programs have network before the test", () => assert(online(PROBE) && online(CURL), "no network"));
await step("installer opens", async () => { start(T + "\\AppRoute-1.0.exe"); await title("Установить AppRoute"); await shot("1-installer"); });
if (failed) {   // nothing below can work, so say why
  console.log("node " + process.version, "WebSocket:", typeof WebSocket);
  console.log("targets:", await fetch("http://127.0.0.1:9222/json").then(r => r.text()).catch(e => String(e.cause ?? e)));
  console.log(ps("Get-CimInstance Win32_Process -Filter \"Name='msedgewebview2.exe'\" | Select-Object -First 1 -ExpandProperty CommandLine"));
  for (const t of await targets()) console.log(await cdp(t, "Runtime.evaluate", { expression: "document.title", returnByValue: true }).then(JSON.stringify, String));
  process.exit(1);
}
await step("installs and opens", async () => { await click("Установить"); await title("Введи ключ доступа"); await shot("2-key"); });
await step("files, shortcut, autostart and app list", () => {
  assert(existsSync(EXE), "no exe"); assert(existsSync(LINK), "no shortcut");
  assert(ps("(Get-ScheduledTask AppRoute).Principal.RunLevel") === "Highest", "no task");
  assert(ps("(Get-ItemProperty HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\AppRoute).DisplayVersion") === "1.0", "not in the list of apps");
});
const enterKey = key => js(`(() => { const k = document.getElementById("key"); k.value = ${JSON.stringify(key)}; k.dispatchEvent(new Event("input")); })()`).then(() => click("Продолжить"));
await step("wrong key refused", async () => { await enterKey("AR-wrong"); await until("error text", () => js("document.querySelector('.error')?.textContent")); });
await step("right key accepted", async () => { await enterKey(readFileSync(T + "\\access", "utf8").trim()); await title("Защита выключена"); });
await step("key counted", async () => { await until("counted", async () => (await state("counted"))?.length === 1); });
await step("without VPN the listed program has no network, others do", async () => {
  await js(`send("add", ${JSON.stringify(PROBE)})`); await until("listed", async () => (await state("apps"))?.length === 1);
  await click("Включить защиту"); await title("VPN отключён");
  assert(!online(PROBE), "LEAK: listed program is online"); assert(online(CURL), "another program lost network");
  await sleep(12000); assert(await state("working"), "self-test says the firewall does not block"); await shot("3-blocked");
});
await step("with VPN it is online", async () => { vpnOn(); await title("Защита включена"); await until("online", () => online(PROBE));
  await until("country and IP", async () => /^\d+\.\d+\.\d+\.\d+$/.test(await state("ip")) && (await js("document.querySelector('.place').textContent")).includes(", "));
  const shown = () => js("document.querySelector('.ip').textContent"), ip = await state("ip");
  assert((await shown()).endsWith(".•••.•••"), "IP is not hidden: " + await shown()); await shot("4-vpn");
  await js("document.querySelector('.ip').click()"); assert(await shown() === ip, "click does not show the IP");
  await until("IP hides again", async () => (await shown()).endsWith("•"), 20);
  // The check may end before the next look at the state.
  await js(`(() => { const old = window.update; window.update = s => { if (s.ipCheck === "busy") window.checked = true; old(s); }; })()`);
  await js("document.querySelector('.recheck').click()"); await until("check starts", () => js("window.checked === true"), 5);
  await until("check ends", async () => (await state("ipCheck")) === "", 20); assert(await state("ip") === ip, "IP lost after the check"); });
await step("wrong country cuts the network, even for an open connection", async () => {
  const now = await state("country"); assert(/^[A-Z]{2}$/.test(now), "country unknown");
  // Gives up by itself when nothing arrives for 5 seconds.
  const p = spawn(PROBE, ["-sL", "--limit-rate", "300k", "--speed-limit", "1", "--speed-time", "5", "-o", "NUL", "https://go.dev/dl/go1.26.1.src.tar.gz"], { stdio: "ignore" });
  await sleep(4000); assert(p.exitCode === null, "download did not start");
  await js('send("countries", "AQ")'); await title("Не та страна"); await shot("5-country");
  for (let i = 0; i < 3; i++) assert(!online(PROBE, 3), "LEAK through the wrong country");
  assert(online(CURL), "another program lost network");
  await until("open connection cut", () => p.exitCode !== null, 25); assert(p.exitCode !== 0, "the open connection went on");
  await sleep(12000); assert(await state("country") === now, "AppRoute lost sight of the country");
});
await step("right country opens it again", async () => {
  await js('send("countries", "AQ," + state.country)'); await title("Защита включена"); await until("online", () => online(PROBE));
});
await step("VPN drops: no network at once", async () => {
  await vpnOff();
  for (let i = 0; i < 8; i++) assert(!online(PROBE, 2), "LEAK after the VPN dropped");
  assert(online(CURL), "another program lost network"); assert(!(await state("ip")), "the old IP is still shown");
});
await step("VPN drops while AppRoute is closed: still no network", async () => {
  vpnOn(); await title("Защита включена"); await until("online", () => online(PROBE)); await js('send("countries", "")');
  await click("Выйти"); await until("closed", () => !ps("(Get-Process AppRoute -ErrorAction SilentlyContinue).Id"));
  assert(online(PROBE), "lost network with the VPN on");
  await vpnOff(); for (let i = 0; i < 5; i++) assert(!online(PROBE, 2), "LEAK with AppRoute closed");
  start(EXE); await title("VPN отключён");
});
await step("updates itself to 1.1", async () => {
  await click("Обновить"); await until("version 1.1", async () => (await state("version")) === "1.1", 60);
  await until("cleaned up", () => !existsSync(EXE + ".old"));
  assert(ps("(Get-ItemProperty HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\AppRoute).DisplayVersion") === "1.1", "old version in the list of apps");
  assert(!online(PROBE), "LEAK after the update");
});
await step("switching off closes the listed program", async () => {
  const p = spawn(PROBE, ["-sN", "http://127.0.0.1:8099/hold"], { stdio: "ignore" }); await sleep(1500);
  await click("Выключить"); await click("Закрыть и выключить"); await title("Защита выключена");
  assert(p.exitCode !== null || p.signalCode !== null, "program still runs"); assert(online(PROBE), "still blocked");
});
await step("uninstalls completely", async () => {
  await click("Включить защиту"); await title("VPN отключён");
  start(EXE, "--uninstall"); await answer(6); await sleep(3000); await answer(0);
  await until("files removed", () => !existsSync(EXE) && !existsSync(process.env.APPDATA + "\\AppRoute"));
  assert(!existsSync(LINK), "shortcut left"); assert(rules() === 0, "firewall rules left: " + rules());
  assert(ps("(Get-ScheduledTask AppRoute -ErrorAction SilentlyContinue).TaskName") === "", "task left"); assert(online(PROBE), "still blocked");
});
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
