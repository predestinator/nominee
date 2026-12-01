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
- NomineeReactive (Lasna): TODO
- NomineeVault (Sepolia): TODO

## Transactions showing the loop
See `deployments/testnet-txs.md`. TODO: paste the CheckIn, react, WarnRequested, warn() callback, ReleaseRequested, release() callback and Done rows here.

## Links
- Repo: TODO (github.com/Predestinator/nominee)
- Demo video: TODO
- Dashboard: TODO (predestinator.github.io/nominee)

## Next steps
- Multiple vaults per reactive contract, so one subscription set serves many families
- Cron10000 and multi-month timeouts as the default for real use
- Telegram or email alerts that listen for the `Warning` event
- Unichain and Base vaults watched by one reactive contract
