// Records the local demo: drives the owner through cast while capturing the dashboard.
import { chromium } from "playwright-core";
import { execFileSync } from "node:child_process";
import fs from "node:fs";

const cfg = JSON.parse(fs.readFileSync("../deployments/local.json", "utf8"));
const OWNER_KEY = "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d";
const cast = (...a) => execFileSync(`${process.env.HOME}/.foundry/bin/cast`, a, { encoding: "utf8" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const browser = await chromium.launch({ executablePath: process.env.CHROME ?? "/usr/bin/google-chrome", headless: true });
const ctx = await browser.newContext({ viewport: { width: 1280, height: 860 }, recordVideo: { dir: "../demo/raw", size: { width: 1280, height: 860 } } });
const page = await ctx.newPage();
await page.goto("http://127.0.0.1:8080/?config=config.local.json");

async function caption(text) {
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

const until = async (fn, ms = 120000) => {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    if (await fn()) return;
    await sleep(500);
  }
  throw new Error("timed out");
};
const status = () => page.textContent("#status");

await sleep(2500);
await caption(`Nominee: a vault on the origin chain plus a reactive contract on Reactive Network. Demo timeout is ${cfg.timeout}s (a real one would be 30-90 days).`);
await sleep(5000);
await caption("The owner checks in on the vault. Reactive picks up the CheckIn event and resets the clock.");
cast("send", "-q", "--rpc-url", cfg.rpc, "--private-key", OWNER_KEY, cfg.vault, "checkIn()");
await sleep(6000);
await caption("Now the owner goes quiet. A cron subscription on Reactive checks the silence every tick.");
await until(async () => (await status()).startsWith("Warning"));
await caption("Silence crossed the warning window. Reactive sent a warn() callback to the vault: the owner (or an app watching) gets one last nudge.");
await sleep(7000);
await caption("The owner never opens the vault app, but sends some tUSDC from the same wallet. Any ERC-20 transfer by the owner counts as a sign of life.");
cast("send", "-q", "--rpc-url", cfg.rpc, "--private-key", OWNER_KEY, cfg.token, "transfer(address,uint256)", "0x000000000000000000000000000000000000dEaD", "1000000");
await until(async () => (await status()) === "Owner active");
await sleep(5000);
await caption("Clock reset. This time the owner really stops showing up.");
await until(async () => (await status()).startsWith("Warning"));
await caption("Warning again. No reply this time.");
await until(async () => (await status()).startsWith("Released"));
await caption("Timeout hit. Reactive called release(): ETH and tokens split 60/40 between the nominees. When the Released event came back, the reactive contract unsubscribed from cron and stopped paying for ticks.");
await sleep(9000);
await ctx.close();
await browser.close();
const raw = fs.readdirSync("../demo/raw").filter((f) => f.endsWith(".webm")).map((f) => `../demo/raw/${f}`);
console.log(raw.at(-1));
