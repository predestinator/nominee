// Lists the full testnet loop with explorer links: origin events on Sepolia,
// reactive transactions on Lasna, and the callback transactions they produced.
import { ethers } from "ethers";
import fs from "node:fs";

const cfg = JSON.parse(fs.readFileSync("../deployments/testnet.json", "utf8"));
const SYSTEM = "0x8888888888888888888888888888888888888888";
const origin = new ethers.JsonRpcProvider(cfg.rpc);
const reactive = new ethers.JsonRpcProvider(cfg.reactiveRpc);
const vault = new ethers.Interface(["event CheckIn(address indexed owner)", "event Warning(uint256 releaseAt)", "event Released(uint256 ethAmount)", "event Deposit(address indexed from, uint256 amount)", "event NomineesSet(address[] wallets, uint16[] bps)", "event TokenAdded(address indexed token)"]);
const rsc = new ethers.Interface(["event Seen(uint256 at, uint256 originTx)", "event WarnRequested(uint256 releaseAt)", "event ReleaseRequested(uint256 silentFor)", "event Done()"]);
const system = new ethers.Contract(SYSTEM, ["function getCallbacks(uint256) view returns (tuple(uint256 blockNumber, address sender, uint256 index, uint256 chainId, uint256 txHash, bytes err)[])"], reactive);

// Scan from the block the contract was deployed in, in 5000-block pages
// (public RPCs prune or cap wide eth_getLogs ranges).
async function logs(provider, address, deployTx) {
  const head = await provider.getBlockNumber();
  const start = (await provider.getTransactionReceipt(deployTx)).blockNumber;
  const out = [];
  for (let from = start; from <= head; from += 5000) {
    out.push(...(await provider.getLogs({ address, fromBlock: from, toBlock: Math.min(head, from + 4999) })));
  }
  return out;
}

const rows = [];
for (const l of await logs(origin, cfg.vault, cfg.txs.deployVault)) {
  const ev = vault.parseLog(l);
  if (!ev) continue;
  const b = await origin.getBlock(l.blockNumber);
  rows.push({ ts: b.timestamp, chain: "Sepolia", what: ev.name, link: `${cfg.explorer}/tx/${l.transactionHash}` });
}
for (const l of await logs(reactive, cfg.reactive, cfg.txs.deployReactive)) {
  const ev = rsc.parseLog(l);
  if (!ev) continue;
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
