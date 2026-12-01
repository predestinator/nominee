// Records the testnet demo: dashboard pointed at Sepolia + Lasna, owner checks in,
// then goes quiet until Reactive warns and pays out. Writes caption timestamps
// so the long idle stretches can be sped up afterwards.
import { chromium } from "playwright-core";
import { execFileSync } from "node:child_process";
import fs from "node:fs";

const cfg = JSON.parse(fs.readFileSync("../deployments/testnet.json", "utf8"));
const KEY = process.env.PRIVATE_KEY;
const cast = (...a) => execFileSync(`${process.env.HOME}/.foundry/bin/cast`, a, { encoding: "utf8" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const t0 = Date.now();
const marks = [];

const browser = await chromium.launch({ executablePath: process.env.CHROME ?? "/usr/bin/google-chrome", headless: true });
const ctx = await browser.newContext({ viewport: { width: 1280, height: 860 }, recordVideo: { dir: "../demo/raw-testnet", size: { width: 1280, height: 860 } } });
const page = await ctx.newPage();
await page.goto("http://127.0.0.1:8080/?config=config.json");

async function caption(text, tag) {
  marks.push({ t: (Date.now() - t0) / 1000, tag });
  console.log(new Date().toISOString(), tag);
  await page.evaluate((t) => {
    let el = document.getElementById("cap");
    if (!el) {
      el = document.createElement("div");
      el.id = "cap";
      el.style.cssText = "position:fixed;right:24px;top:24px;width:360px;padding:14px 16px;background:#fffbe6;color:#1a1a1a;border-radius:10px;font:15px/1.45 system-ui;box-shadow:0 6px 24px rgba(0,0,0,.4);z-index:9";
      document.body.appendChild(el);
    }
    el.textContent = t;
  }, text);
}
const until = async (fn, ms = 1800000) => {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (await fn().catch(() => false)) return;
    await sleep(1000);
  }
  throw new Error("timed out");
};
const status = () => page.textContent("#status");

await sleep(4000);
await caption(`Live on testnet: the vault is on Ethereum Sepolia, the reactive contract on Reactive Lasna. Demo timeout ${cfg.timeout}s, warning ${cfg.warn}s before (real use: 30-90 days).`, "intro");
await sleep(8000);
await caption("The owner checks in on the Sepolia vault. Reactive Network picks up the CheckIn event and resets the clock on Lasna.", "checkin");
const tx = cast("send", "--json", "--rpc-url", cfg.rpc, "--private-key", KEY, cfg.vault, "checkIn()");
fs.writeFileSync("../demo/testnet-checkin.json", tx);
await sleep(15000);
await caption("Now the owner goes quiet. A Cron100 subscription on Lasna checks the silence on every tick. (Idle stretches are sped up.)", "quiet");
await until(async () => (await status()).startsWith("Warning"));
await caption("Silence crossed the warning window. The reactive contract sent a warn() callback to the vault on Sepolia: one last nudge before payout.", "warning");
await sleep(12000);
await caption("The owner never comes back...", "waiting");
await until(async () => (await status()).startsWith("Released"));
await caption("Timeout hit. Reactive called release() on Sepolia: the vault split its ETH 60/40 between the two nominees. The Released event went back to Lasna and the reactive contract unsubscribed from cron.", "released");
await sleep(20000);
marks.push({ t: (Date.now() - t0) / 1000, tag: "end" });
fs.writeFileSync("../demo/testnet-marks.json", JSON.stringify(marks, null, 1));
await ctx.close();
await browser.close();
console.log(fs.readdirSync("../demo/raw-testnet").filter((f) => f.endsWith(".webm")).map((f) => `../demo/raw-testnet/${f}`).at(-1));
