// Lists the full testnet loop with explorer links: origin events on Sepolia,
// reactive transactions on Lasna, and the callback transactions they produced.
import { ethers } from "ethers";
import fs from "node:fs";

const cfg = JSON.parse(fs.readFileSync("../deployments/testnet.json", "utf8"));
const SYSTEM = "0x8888888888888888888888888888888888888888";
const origin = new ethers.JsonRpcProvider(cfg.rpc);
const reactive = new ethers.JsonRpcProvider(cfg.reactiveRpc);
const vault = new ethers.Interface(["event CheckIn(address indexed owner)", "event Warning(uint256 releaseAt)", "event Released(uint256 ethAmount)", "event Deposit(address indexed from, uint256 amount)"]);
const rsc = new ethers.Interface(["event Seen(uint256 at, uint256 originTx)", "event WarnRequested(uint256 releaseAt)", "event ReleaseRequested(uint256 silentFor)", "event Done()"]);
const system = new ethers.Contract(SYSTEM, ["function getCallbacks(uint256) view returns (tuple(uint256 blockNumber, address sender, uint256 index, uint256 chainId, uint256 txHash, bytes err)[])"], reactive);

async function logs(provider, address, blocks) {
  const head = await provider.getBlockNumber();
  const out = [];
  for (let to = head; to > head - blocks; to -= 5000) {
    out.push(...(await provider.getLogs({ address, fromBlock: Math.max(0, to - 4999), toBlock: to })));
  }
  return out;
}

const rows = [];
for (const l of await logs(origin, cfg.vault, Number(process.env.ORIGIN_BLOCKS ?? 20000))) {
  const ev = vault.parseLog(l);
  const b = await origin.getBlock(l.blockNumber);
  rows.push({ ts: b.timestamp, chain: "Sepolia", what: ev.name, link: `${cfg.explorer}/tx/${l.transactionHash}` });
}
for (const l of await logs(reactive, cfg.reactive, Number(process.env.REACTIVE_BLOCKS ?? 30000))) {
  const ev = rsc.parseLog(l);
  const b = await reactive.getBlock(l.blockNumber);
  let extra = "";
  if (ev.name === "WarnRequested" || ev.name === "ReleaseRequested") {
    const cbs = await system.getCallbacks(l.transactionHash).catch(() => []);
    extra = cbs.map((c) => ` → callback ${cfg.explorer}/tx/${ethers.toBeHex(c.txHash, 32)}${c.err !== "0x" ? " (failed)" : ""}`).join("");
  }
  if (ev.name === "Seen") extra = ` (origin tx ${ethers.toBeHex(ev.args.originTx, 32)})`;
  rows.push({ ts: b.timestamp, chain: "Lasna", what: ev.name + extra, link: `${cfg.reactiveExplorer}/tx/${l.transactionHash}` });
}
rows.sort((a, b) => a.ts - b.ts);
const md = ["| time (UTC) | chain | event | tx |", "|---|---|---|---|",
  ...rows.map((r) => `| ${new Date(r.ts * 1000).toISOString().slice(11, 19)} | ${r.chain} | ${r.what} | ${r.link} |`)].join("\n");
fs.writeFileSync("../deployments/testnet-txs.md", md + "\n");
console.log(md);
