// Plays the part of Reactive Network on a local anvil chain: forwards matching
// logs to react(), fires cron ticks, and delivers requested callbacks through
// MockProxy. Testnet runs use the real network instead.
import { ethers } from "ethers";
import fs from "node:fs";

const cfg = JSON.parse(fs.readFileSync(process.argv[2] ?? "deployments/local.json", "utf8"));
const CRON_SECS = Number(process.env.CRON_SECS ?? 5);
const SYSTEM = "0x8888888888888888888888888888888888888888";
const CRON_SOURCE = "0x0000000000000000000000000000000000fffFfF";
const IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313adn;

const provider = new ethers.JsonRpcProvider(cfg.rpc, undefined, { polling: true, pollingInterval: 500 });
await provider.send("anvil_impersonateAccount", [SYSTEM]);
await provider.send("anvil_setBalance", [SYSTEM, "0x56BC75E2D63100000"]);
const systemSigner = await provider.getSigner(SYSTEM);
const relayer = await provider.getSigner(0);

const sysAbi = [
  "function subCount() view returns (uint256)",
  "function subs(uint256) view returns (uint256 chainId, address origin, uint256 topic0, uint256 topic1, bool active)",
  "event CallbackRequest(uint256 indexed chainId, address indexed sender, address indexed recipient, uint64 gasLimit, bytes payload)",
];
const sys = new ethers.Contract(SYSTEM, sysAbi, provider);
const recordType = "tuple(uint256 chainId,address contractAddress,uint256 topic0,uint256 topic1,uint256 topic2,uint256 topic3,bytes data,uint256 blockNumber,uint256 opCode,uint256 blockHash,uint256 txHash,uint256 logIndex)";
const rsc = new ethers.Contract(
  cfg.reactive,
  [`function react(${recordType} log)`, "event WarnRequested(uint256 releaseAt)", "event ReleaseRequested(uint256 silentFor)", "event Done()"],
  systemSigner,
);
const proxy = new ethers.Contract(cfg.proxy, ["function deliver(address,address,uint64,bytes) returns (bool)"], relayer);

const t0 = Date.now();
const stamp = () => `[${String(Math.round((Date.now() - t0) / 1000)).padStart(3)}s]`;
const say = (...a) => console.log(stamp(), ...a);
const names = {};
for (const sig of ["CheckIn(address)", "Released(uint256)", "Transfer(address,address,uint256)", "Warning(uint256)", "Deposit(address,uint256)"]) {
  names[ethers.id(sig)] = sig.split("(")[0];
}

async function activeSubs() {
  const n = Number(await sys.subCount());
  const out = [];
  for (let i = 0; i < n; i++) {
    const s = await sys.subs(i);
    if (s.active) out.push(s);
  }
  return out;
}

const matches = (s, log, chainId) =>
  s.chainId === chainId &&
  (s.origin === ethers.ZeroAddress || s.origin.toLowerCase() === log.address.toLowerCase()) &&
  s.topic0 === BigInt(log.topics[0] ?? 0) &&
  (s.topic1 === IGNORE || s.topic1 === BigInt(log.topics[1] ?? 0));

async function react(record, label) {
  const tx = await rsc.react(record, { gasLimit: 900_000 });
  const rc = await tx.wait();
  say(`reactive  react(${label})  tx ${tx.hash.slice(0, 18)}…`);
  report(rc);
}

const toRecord = (log, chainId) => ({
  chainId,
  contractAddress: log.address,
  topic0: BigInt(log.topics[0] ?? 0),
  topic1: BigInt(log.topics[1] ?? 0),
  topic2: BigInt(log.topics[2] ?? 0),
  topic3: BigInt(log.topics[3] ?? 0),
  data: log.data,
  blockNumber: log.blockNumber,
  opCode: log.topics.length,
  blockHash: BigInt(log.blockHash),
  txHash: BigInt(log.transactionHash),
  logIndex: log.index,
});

function report(rc, cronTx) {
  for (const log of rc.logs) {
    let ev;
    try {
      ev = rsc.interface.parseLog(log);
    } catch {
      continue;
    }
    if (!ev) continue;
    const where = cronTx ? `cron tick  tx ${cronTx.slice(0, 18)}…  ` : "";
    if (ev.name === "WarnRequested") say(`reactive  ${where}owner silent, warning requested`);
    if (ev.name === "ReleaseRequested") say(`reactive  ${where}silent ${ev.args.silentFor}s, release requested`);
    if (ev.name === "Done") say("reactive  Released seen on origin, cron unsubscribed. Done.");
  }
}

let busy = false;
let next = (await provider.getBlockNumber()) + 1;
const chainId = BigInt(cfg.chainId);

async function pump() {
  if (busy) return;
  busy = true;
  try {
    const head = await provider.getBlockNumber();
    if (head < next) return;
    const logs = await provider.getLogs({ fromBlock: next, toBlock: head });
    next = head + 1;
    const subs = await activeSubs();
    for (const log of logs) {
      if (log.address.toLowerCase() === SYSTEM.toLowerCase()) {
        const ev = sys.interface.parseLog(log);
        const tx = await proxy.deliver(ev.args.sender, ev.args.recipient, ev.args.gasLimit, ev.args.payload, {
          gasLimit: ev.args.gasLimit + 200_000n,
        });
        const rc = await tx.wait();
        const fn = ev.args.payload.startsWith(ethers.id("release(address)").slice(0, 10)) ? "release" : "warn";
        const ok = rc.logs.some((l) => l.address.toLowerCase() === ev.args.recipient.toLowerCase());
        say(`callback  vault.${fn}()  tx ${tx.hash.slice(0, 18)}…${ok ? "" : "  (no effect)"}`);
        continue;
      }
      if (subs.some((s) => matches(s, log, chainId))) {
        say(`origin    ${names[log.topics[0]] ?? "event"} from ${log.address.slice(0, 10)}…  tx ${log.transactionHash.slice(0, 18)}…`);
        await react(toRecord(log, chainId), names[log.topics[0]] ?? "event");
      }
    }
  } finally {
    busy = false;
  }
}

async function cron() {
  const subs = await activeSubs();
  const cronSub = subs.find((s) => s.origin.toLowerCase() === CRON_SOURCE.toLowerCase());
  if (!cronSub || busy) return;
  busy = true;
  try {
    const head = await provider.getBlock("latest");
    const record = toRecord(
      { address: CRON_SOURCE, topics: [ethers.toBeHex(cronSub.topic0, 32)], data: "0x", blockNumber: head.number, blockHash: head.hash, transactionHash: ethers.ZeroHash, index: 0 },
      chainId,
    );
    const tx = await rsc.react(record, { gasLimit: 900_000 });
    report(await tx.wait(), tx.hash);
  } finally {
    busy = false;
  }
}

say(`relaying for ${cfg.reactive} (cron every ${CRON_SECS}s)`);
setInterval(() => pump().catch((e) => say("pump error", e.shortMessage ?? e.message)), 700);
setInterval(() => cron().catch((e) => say("cron error", e.shortMessage ?? e.message)), CRON_SECS * 1000);
