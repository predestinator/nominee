const params = new URLSearchParams(location.search);
const VAULT_ABI = [
  "function owner() view returns (address)",
  "function released() view returns (bool)",
  "function warnedReleaseAt() view returns (uint256)",
  "function nominees() view returns (tuple(address wallet, uint16 bps)[])",
  "function tokens(uint256) view returns (address)",
  "function tokenCount() view returns (uint256)",
  "function checkIn()",
  "event CheckIn(address indexed owner)",
  "event Deposit(address indexed from, uint256 amount)",
  "event Warning(uint256 releaseAt)",
  "event Released(uint256 ethAmount)",
];
const RSC_ABI = [
  "function lastSeen() view returns (uint256)",
  "function timeout() view returns (uint256)",
  "function warnWindow() view returns (uint256)",
  "function releaseSent() view returns (bool)",
  "function done() view returns (bool)",
  "event Seen(uint256 at, uint256 originTx)",
  "event WarnRequested(uint256 releaseAt)",
  "event ReleaseRequested(uint256 silentFor)",
  "event Done()",
];
const ERC20_ABI = ["function balanceOf(address) view returns (uint256)", "function symbol() view returns (string)"];
const $ = (id) => document.getElementById(id);
const short = (a) => a.slice(0, 6) + "…" + a.slice(-4);
const dur = (s) => {
  s = Math.max(0, Math.round(s));
  if (s >= 86400) return `${Math.floor(s / 86400)}d ${Math.floor((s % 86400) / 3600)}h`;
  if (s >= 3600) return `${Math.floor(s / 3600)}h ${Math.floor((s % 3600) / 60)}m`;
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};

let cfg, origin, reactive, vault, rsc, state = {};
const seenLogs = new Set();
let fromOrigin, fromReactive;

async function init() {
  cfg = await (await fetch(params.get("config") ?? "config.json", { cache: "no-store" })).json();
  origin = new ethers.JsonRpcProvider(cfg.rpc);
  reactive = cfg.reactiveRpc === cfg.rpc ? origin : new ethers.JsonRpcProvider(cfg.reactiveRpc);
  vault = new ethers.Contract(cfg.vault, VAULT_ABI, origin);
  rsc = new ethers.Contract(cfg.reactive, RSC_ABI, reactive);
  $("chainName").textContent = cfg.chainId === 11155111 ? "Sepolia" : `chain ${cfg.chainId}`;
  $("vaultAddr").textContent = cfg.vault;
  $("fVault").textContent = short(cfg.vault);
  $("fRsc").textContent = short(cfg.reactive);
  fromOrigin = cfg.originFromBlock ?? Math.max(0, (await origin.getBlockNumber()) - (cfg.logBlocks ?? 4000));
  fromReactive = cfg.reactiveFromBlock ?? Math.max(0, (await reactive.getBlockNumber()) - (cfg.logBlocks ?? 4000));
  $("checkIn").disabled = !window.ethereum;
  $("checkIn").onclick = checkIn;
  await refresh();
  setInterval(refresh, 2000);
  setInterval(paint, 250);
}

async function refresh() {
  const [owner, released, warnedAt, noms, bal, lastSeen, timeout, warnWin, done, head] = await Promise.all([
    vault.owner(), vault.released(), vault.warnedReleaseAt(), vault.nominees(), origin.getBalance(cfg.vault),
    rsc.lastSeen(), rsc.timeout(), rsc.warnWindow(), rsc.done(), reactive.getBlock("latest"),
  ]);
  state = { owner, released, warnedAt: Number(warnedAt), lastSeen: Number(lastSeen), timeout: Number(timeout),
    warnWin: Number(warnWin), done, chainNow: head.timestamp, fetchedAt: Date.now() / 1000 };
  $("balance").textContent = `${Number(ethers.formatEther(bal)).toFixed(4)} ETH`;
  $("nominees").innerHTML = noms.map((n) => `<li><span class="mono">${short(n.wallet)}</span> · ${Number(n.bps) / 100}%</li>`).join("");
  $("timeout").textContent = dur(state.timeout);
  $("warnWin").textContent = dur(state.warnWin);
  await refreshTokens();
  await pullLogs();
}

async function refreshTokens() {
  const n = Number(await vault.tokenCount());
  const rows = [];
  for (let i = 0; i < n; i++) {
    const t = new ethers.Contract(await vault.tokens(i), ERC20_ABI, origin);
    const [b, sym] = await Promise.all([t.balanceOf(cfg.vault), t.symbol().catch(() => "TOKEN")]);
    rows.push(`${ethers.formatUnits(b, 6)} ${sym}`);
  }
  $("tokenList").textContent = rows.join(" · ");
}

function paint() {
  if (!state.timeout) return;
  const now = state.chainNow + (Date.now() / 1000 - state.fetchedAt);
  const silent = now - state.lastSeen;
  const left = state.timeout - silent;
  const card = $("statusCard");
  card.classList.remove("alive", "warning", "released");
  if (state.released) {
    card.classList.add("released");
    $("status").textContent = "Released to nominees";
    $("countdown").textContent = "0:00";
    $("barFill").style.width = "100%";
  } else if (left <= state.warnWin) {
    card.classList.add("warning");
    $("status").textContent = left > 0 ? "Warning sent · check in or the vault opens" : "Release in progress";
    $("countdown").textContent = dur(left);
    $("barFill").style.width = `${Math.min(100, (silent / state.timeout) * 100)}%`;
  } else {
    card.classList.add("alive");
    $("status").textContent = "Owner active";
    $("countdown").textContent = dur(left);
    $("barFill").style.width = `${Math.min(100, (silent / state.timeout) * 100)}%`;
  }
  $("lastSeen").textContent = `${dur(silent)} ago`;
}

const LABELS = {
  CheckIn: ["origin", "owner checked in on the vault"],
  Deposit: ["origin", "deposit into the vault"],
  Seen: ["reactive", "react(): sign of life recorded, clock reset"],
  WarnRequested: ["reactive", "cron tick: owner silent, warn callback requested"],
  Warning: ["callback", "vault.warn() delivered"],
  ReleaseRequested: ["reactive", "cron tick: timeout hit, release callback requested"],
  Released: ["callback", "vault.release() delivered, estate paid out"],
  Done: ["reactive", "react(): Released seen, cron unsubscribed"],
};

async function pullLogs() {
  const [oHead, rHead] = await Promise.all([origin.getBlockNumber(), reactive.getBlockNumber()]);
  // Lasna caps getLogs at 30000 blocks, so walk the range in chunks.
  const fetch = async (provider, contract, from, to) => {
    const out = [];
    for (let a = from; a <= to; a += 10000) {
      const logs = await provider.getLogs({ address: contract.target, fromBlock: a, toBlock: Math.min(a + 9999, to) });
      out.push(...logs.map((l) => ({ l, ev: contract.interface.parseLog(l), provider })));
    }
    return out;
  };
  const items = [...(await fetch(origin, vault, fromOrigin, oHead)), ...(await fetch(reactive, rsc, fromReactive, rHead))];
  fromOrigin = oHead + 1;
  fromReactive = rHead + 1;
  for (const { l, ev, provider } of items) {
    const key = l.transactionHash + l.index;
    if (!ev || seenLogs.has(key)) continue;
    seenLogs.add(key);
    const block = await provider.getBlock(l.blockNumber);
    const [kind, text] = LABELS[ev.name] ?? ["origin", ev.name];
    const base = provider === origin ? cfg.explorer : cfg.reactiveExplorer;
    const link = base ? `<a href="${base}/tx/${l.transactionHash}" target="_blank">${short(l.transactionHash)}</a>` : short(l.transactionHash);
    const li = document.createElement("li");
    li.dataset.ts = block.timestamp;
    li.innerHTML = `<span class="t">${new Date(block.timestamp * 1000).toLocaleTimeString()}</span><span class="k-${kind}">${kind}</span><span>${text} · ${link}</span>`;
    const list = $("log");
    const after = [...list.children].find((c) => Number(c.dataset.ts) < block.timestamp);
    list.insertBefore(li, after ?? null);
  }
}

async function checkIn() {
  const browser = new ethers.BrowserProvider(window.ethereum);
  await browser.send("wallet_switchEthereumChain", [{ chainId: ethers.toBeHex(cfg.chainId) }]);
  const signer = await browser.getSigner();
  await (await vault.connect(signer).checkIn()).wait();
  refresh();
}

init().catch((e) => { $("status").textContent = "Could not load: " + e.message; });
