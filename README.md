# Nominee

A dead man's switch for a crypto wallet, built on Reactive Network.

In India every bank account and demat account asks you for a nominee. A self-custody wallet has nothing like it: if the owner dies or loses access, the funds sit there forever. Nominee fixes that for one vault. You put ETH and a few ERC-20s in it, name who gets what, and carry on with your life. As long as you keep using your wallet, nothing happens. If you go silent for longer than the timeout you picked, Reactive Network warns you once and then pays the nominees.

There is no server and no keeper bot. The reactive contract on Reactive Network does the watching.

![demo](demo/nominee-local-demo.gif)

- Live dashboard (reads the Sepolia + Lasna deployment below): https://predestinator.github.io/nominee/
- Demo video (2:29, live testnet run): https://youtu.be/wL21Tjgss3c
- Repo: https://github.com/predestinator/nominee

## Live on testnet

| contract | network | address |
|---|---|---|
| NomineeReactive | Reactive Lasna | [`0x38d8f305664234d8B2Aa9f60dbC2d2adf13Fc0FA`](https://lasna.reactscan.net/address/0x38d8f305664234d8B2Aa9f60dbC2d2adf13Fc0FA) |
| NomineeVault | Ethereum Sepolia | [`0x0f7336A8aD759246Dc9c0826cFe8aE97a9599a2d`](https://sepolia.etherscan.io/address/0x0f7336A8aD759246Dc9c0826cFe8aE97a9599a2d) |

One full loop ran on 1 Dec 2026 with a 15-minute timeout: check-in, warning callback at 8 minutes, release callback at 15 minutes paying 0.003 ETH and 0.002 ETH to the two nominees, then the reactive contract unsubscribed from cron. Every transaction is listed with explorer links in [`deployments/testnet-txs.md`](deployments/testnet-txs.md). The run is recorded in `demo/nominee-testnet-demo.mp4` (idle stretches sped up 16x); `demo/nominee-local-demo.mp4` is the same story on the local stack.

## How it works

```
 Sepolia (origin + destination)                 Reactive Lasna
 ┌──────────────────────────┐   CheckIn       ┌───────────────────────────┐
 │ NomineeVault             │ ──────────────▶ │ NomineeReactive           │
 │  holds ETH + ERC-20s     │   Released      │  lastSeen, timeout        │
 │  nominees + shares       │ ──────────────▶ │                           │
 └──────────────────────────┘                 │  subscriptions:           │
 ┌──────────────────────────┐   Transfer      │   vault CheckIn           │
 │ any ERC-20, from = owner │ ──────────────▶ │   vault Released          │
 └──────────────────────────┘                 │   ERC-20 Transfer(owner)  │
              ▲                               │   Cron100 on Reactive     │
              │  warn() / release() callbacks │                           │
              └────────────────────────────── │                           │
                                              └───────────────────────────┘
```

1. `NomineeVault` lives on Sepolia. The owner can deposit, withdraw, change nominees and call `checkIn()`. Each of those emits `CheckIn`.
2. `NomineeReactive` lives on Reactive Lasna. It subscribes to the vault's `CheckIn` and `Released` events, to every ERC-20 `Transfer` on Sepolia whose `from` is the owner (wildcard contract, topic1 = owner), and to the Cron100 tick on Reactive itself.
3. Any `CheckIn` or owner token transfer resets `lastSeen`. So a normal user who keeps trading or paying people never has to remember to check in.
4. On each cron tick the contract compares the silence with the timeout. Inside the warning window it sends one `warn()` callback, which stores the release time on the vault and emits `Warning` so a wallet or bot can nudge the owner. Past the timeout it sends `release()`.
5. `release()` splits every listed token and then the ETH by the nominees' basis points. A token that reverts on transfer is skipped so it can't lock the rest.
6. The vault's `Released` event comes back to the reactive contract, which unsubscribes from cron so it stops paying for ticks. Until that event arrives it re-sends `release()` on every tick, so a dropped callback gets retried. `release()` is idempotent.

Callbacks are authenticated twice, as the Reactive docs require: `onlyServiceProvider` checks the Sepolia callback proxy and `onlyCallbackSender` checks that the injected sender is our reactive contract.

## Repo layout

```
src/NomineeVault.sol        callback contract on the destination chain
src/NomineeReactive.sol     reactive contract on Reactive Network
test/Nominee.t.sol          21 forge tests, including a full loop fed by recorded logs
test/mocks/                 system contract and callback proxy stand-ins
scripts/local-up.sh         anvil + mocks + both contracts
tools/local-reactive.mjs    plays Reactive Network locally (log relay, cron, callbacks)
scripts/deploy-testnet.sh   Lasna + Sepolia deployment
tools/collect-txs.mjs       pulls the testnet loop into a table with explorer links
tools/record-testnet.mjs    records the dashboard during a live testnet loop
web/                        static dashboard (served by GitHub Pages from the gh-pages branch)
demo/                       recorded demo
```

## Run the tests

```
forge test
```

## Local demo

Needs Foundry, Node 18+ and jq.

```
cd tools && npm install && cd ..
TIMEOUT=45 WARN=20 ./scripts/local-up.sh
(cd tools && node local-reactive.mjs ../deployments/local.json)   # terminal 2
(cd web && python3 -m http.server 8080)                           # terminal 3
```

Open `http://127.0.0.1:8080/?config=config.local.json`, then check in as the owner:

```
cast send --rpc-url http://127.0.0.1:8545 \
  --private-key 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d \
  $(jq -r .vault deployments/local.json) "checkIn()"
```

That key is anvil's public dev account #1. Watch the dashboard go from active to warning to released. `tools/record-demo.mjs` scripts the same story and records it.

## Testnet deployment

1. Copy `.env.example` to `.env`, fill in `PRIVATE_KEY`, `DEPLOYER`, `NOMINEE_A`, `NOMINEE_B`.
2. Put about 0.05 Sepolia ETH on the deployer.
3. `./scripts/deploy-testnet.sh`. It swaps 0.03 Sepolia ETH for lREACT at the official Lasna faucet contract, deploys the reactive contract (funded with 1 lREACT), deploys the vault with a small estate, prepays callback fees at the Sepolia callback proxy and calls `configure()`.
4. Check in once: `cast send --rpc-url $SEPOLIA_RPC --private-key $PRIVATE_KEY <vault> "checkIn()"`, then stay quiet. With the default 900 s timeout the warning lands after about 8 minutes and the release after about 15.
5. `cd tools && node collect-txs.mjs` writes `deployments/testnet-txs.md` with every origin event, reactive transaction and callback.

The dashboard reads `web/config.json`, which the deploy script writes.

## Production notes

For real use set the timeout to 30-90 days and subscribe to Cron10000 (about 3 hours) instead of Cron100, so the contract pays for 8 ticks a day instead of 700. The cron topic is a constructor argument.

## License

MIT
