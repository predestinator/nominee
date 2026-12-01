# DoraHacks BUIDL: Reactive Omni Buildathon

## Name
Nominee

## Tagline
A dead man's switch for your wallet. Go quiet for too long and Reactive Network pays the people you named.

## Track
Set It and Forget It

## Description
Every bank and demat account in India asks for a nominee. A self-custody wallet doesn't, so when an owner dies or loses access the money is stuck for good. Nominee adds that missing piece for crypto.

You deposit ETH and up to eight ERC-20s into a vault on Sepolia and list your nominees with their shares. Then you forget about it. Your normal activity keeps the switch from firing: checking in on the vault, changing nominees, withdrawing, or simply sending any ERC-20 from your wallet. If you stay silent longer than the timeout you chose, Nominee sends one warning on-chain and, if you still don't respond, splits the vault between your nominees.

Nothing runs off-chain. A reactive contract on Reactive Network does all the watching and decides when to act.

The use case is personal: most people who self-custody hold funds their family couldn't reach today. A server-based inheritance service would ask you to trust its uptime and its operators for years.

## How it uses Reactive
The reactive contract `NomineeReactive` on Lasna holds the whole decision. It has four subscriptions:

1. `CheckIn` events from the vault on Sepolia.
2. ERC-20 `Transfer` events on Sepolia from any contract where topic1 is the owner. This uses the wildcard contract filter, so any token the owner moves counts as a sign of life without a list of tokens.
3. Cron100 ticks on Reactive itself, which drive the timer.
4. The vault's `Released` event.

On each sign of life it resets `lastSeen`. On each cron tick it checks how long the owner has been silent. Inside the warning window it calls back `warn()` on the vault; past the timeout it calls back `release()`. When the `Released` event comes back from Sepolia, the contract unsubscribes from cron so it stops paying for ticks. Until then it retries `release()` on every tick, which covers a dropped callback, and `release()` is idempotent.

The vault authenticates every callback with both `onlyServiceProvider` (the Sepolia callback proxy) and `onlyCallbackSender` (our reactive contract).

Without Reactive this needs a keeper bot or a centralised service that has to stay up for years. Here the timer and the event watching live on-chain, and the owner pays a few cents of REACT for it.

## What's in the repo
- `src/NomineeReactive.sol`, `src/NomineeVault.sol`
- 21 forge tests, including a full loop driven by real emitted logs
- A local stack (anvil plus a small relayer that plays Reactive Network) for trying it in two minutes
- Deployment script for Lasna + Sepolia and a script that collects every transaction of the loop with explorer links
- A static dashboard showing the countdown, the vault, the nominees and a live log of origin events, reactive transactions and callbacks

## Deployed contracts (Reactive Lasna + Ethereum Sepolia)
- NomineeReactive (Lasna): [`0x38d8f305664234d8B2Aa9f60dbC2d2adf13Fc0FA`](https://lasna.reactscan.net/address/0x38d8f305664234d8B2Aa9f60dbC2d2adf13Fc0FA) (deploy tx [0xdebcaa39…](https://lasna.reactscan.net/tx/0xdebcaa399e4f05b581a4f5e29c7a7fde86c6081b0dc3424eae5746d83b367d94))
- NomineeVault (Sepolia): [`0x0f7336A8aD759246Dc9c0826cFe8aE97a9599a2d`](https://sepolia.etherscan.io/address/0x0f7336A8aD759246Dc9c0826cFe8aE97a9599a2d) (deploy tx [0x8c0f8498…](https://sepolia.etherscan.io/tx/0x8c0f8498bb03f6092a64e64ad6de5f332b21fec4b50f1be206d794152f198750))
- Callback fees prepaid at the Sepolia callback proxy: [0x65f2a5c0…](https://sepolia.etherscan.io/tx/0x65f2a5c059f44e2814143f7daffb41d98b2edececbdafb2a7941869a7432b979)
- `configure()` on Lasna (subscriptions created): [0x83fe057d…](https://lasna.reactscan.net/tx/0x83fe057d2a2857e2290e018f63c766639dd29c282f4e2317184ce4c16e02fde5)

Demo settings: 900 s timeout, 420 s warning window, 0.005 ETH estate split 60/40.

## Transactions showing the loop
| time (IST, 1 Dec 2026) | chain | step | tx |
|---|---|---|---|
| 09:28:36 | Sepolia | Owner calls `checkIn()`, vault emits `CheckIn` | [0x67aa5170…](https://sepolia.etherscan.io/tx/0x67aa51708e1c26d89f0def942420d28edfe2f7cc3880d4bb9338e31dd3a71893) |
| 09:28:35 | Lasna | `react()` records the sign of life (`Seen`) | [0x526008fb…](https://lasna.reactscan.net/tx/0x526008fbb530e12949ae79b83964de60b3726573b1340f7253f565645738a6a9) |
| 09:36:44 | Lasna | Cron tick: owner silent 8 min, `WarnRequested` | [0xcee9febe…](https://lasna.reactscan.net/tx/0xcee9febeb996a9a8e1b6b6445d0045b4f43179727ef154e3cd66250878a5d6e9) |
| 09:36:48 | Sepolia | `warn()` callback via the callback proxy, vault emits `Warning` | [0x3dd62f44…](https://sepolia.etherscan.io/tx/0x3dd62f441708955b9c0671f1fbb431fb464b72e96fef50f7982f1ca139b36a47) |
| 09:43:56 | Lasna | Cron tick: timeout hit, `ReleaseRequested` | [0x5033dd5e…](https://lasna.reactscan.net/tx/0x5033dd5e780ce92726e516f5fa160b75c4d3184a8ee8d394145d0575ac56e174) |
| 09:44:00 | Sepolia | `release()` callback, 0.003 ETH to nominee A and 0.002 ETH to nominee B, vault emits `Released` | [0x0d661528…](https://sepolia.etherscan.io/tx/0x0d6615280731dce11206f9625f5779daa2084ffa56b9df67bfbed4e6d6fe7e04) |
| 09:44:00 | Lasna | `react()` sees `Released`, unsubscribes from cron (`Done`) | [0x60182f09…](https://lasna.reactscan.net/tx/0x60182f09e109175c77b73cd8af9f45ba70e04fd236f8a883dbe0457e2dfdf28c) |

(The Lasna `Seen` block timestamp reads one second before the Sepolia block that carried the `CheckIn`; the two chains' clocks differ slightly.) Full raw list: `deployments/testnet-txs.md`.

## Links
- Repo: TODO (github.com/Predestinator/nominee)
- Demo video: TODO upload `demo/nominee-testnet-demo.mp4` (2:29, live Sepolia + Lasna run) and paste the link
- Dashboard: TODO (predestinator.github.io/nominee)

## Next steps
- Multiple vaults per reactive contract, so one subscription set serves many families
- Cron10000 and multi-month timeouts as the default for real use
- Telegram or email alerts that listen for the `Warning` event
- Unichain and Base vaults watched by one reactive contract
