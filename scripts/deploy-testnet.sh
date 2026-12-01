#!/usr/bin/env bash
# Deploys NomineeReactive on Reactive Lasna and NomineeVault on Ethereum Sepolia.
# Needs PRIVATE_KEY in .env holding a little Sepolia ETH (about 0.05).
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.foundry/bin"
set -a; source .env; set +a

SEPOLIA_RPC=${SEPOLIA_RPC:-https://ethereum-sepolia-rpc.publicnode.com}
LASNA_RPC=${LASNA_RPC:-https://lasna-rpc.rnk.dev/}
SEPOLIA_PROXY=0xAa14d9Cd0f788Ca23d11805986C1d8bd035D23b4
LASNA_FAUCET=0x9b9BB25f1A81078C544C829c5EB7822d747Cf434
CRON100=0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70
TIMEOUT=${TIMEOUT:-900}
WARN=${WARN:-420}
FAUCET_ETH=${FAUCET_ETH:-0.03ether}
ESTATE=${ESTATE:-0.005ether}
WATCHED=${WATCHED:-$DEPLOYER}
NOMINEE_A=${NOMINEE_A:?set NOMINEE_A in .env}
NOMINEE_B=${NOMINEE_B:?set NOMINEE_B in .env}

me=$(cast wallet address --private-key "$PRIVATE_KEY")
echo "deployer $me"
echo "sepolia  $(cast balance "$me" -e -r "$SEPOLIA_RPC") ETH"
echo "lasna    $(cast balance "$me" -e -r "$LASNA_RPC") lREACT"

if [ "$(cast balance "$me" -r "$LASNA_RPC")" = "0" ]; then
  echo "swapping $FAUCET_ETH Sepolia ETH for lREACT at the Lasna faucet"
  cast send -q --rpc-url "$SEPOLIA_RPC" --private-key "$PRIVATE_KEY" $LASNA_FAUCET "request(address)" "$me" --value "$FAUCET_ETH"
  until [ "$(cast balance "$me" -r "$LASNA_RPC")" != "0" ]; do sleep 5; done
  echo "lasna    $(cast balance "$me" -e -r "$LASNA_RPC") lREACT"
fi

create() {
  local rpc=$1; shift
  forge create --json --broadcast --rpc-url "$rpc" --private-key "$PRIVATE_KEY" "$@" 2>/dev/null
}

out=$(create "$LASNA_RPC" src/NomineeReactive.sol:NomineeReactive --value 1ether \
  --constructor-args "$WATCHED" 11155111 $CRON100 "$TIMEOUT" "$WARN")
RSC=$(jq -r .deployedTo <<<"$out"); RSC_TX=$(jq -r .transactionHash <<<"$out")
echo "reactive $RSC"

out=$(create "$SEPOLIA_RPC" src/NomineeVault.sol:NomineeVault --value "$ESTATE" \
  --constructor-args $SEPOLIA_PROXY "$RSC" "$WATCHED" "[$NOMINEE_A,$NOMINEE_B]" "[6000,4000]")
VAULT=$(jq -r .deployedTo <<<"$out"); VAULT_TX=$(jq -r .transactionHash <<<"$out")
echo "vault    $VAULT"

FUND_TX=$(cast send --json --rpc-url "$SEPOLIA_RPC" --private-key "$PRIVATE_KEY" $SEPOLIA_PROXY "depositTo(address)" "$VAULT" --value 0.005ether | jq -r .transactionHash)
CONF_TX=$(cast send --json --rpc-url "$LASNA_RPC" --private-key "$PRIVATE_KEY" "$RSC" "configure(address)" "$VAULT" | jq -r .transactionHash)

cat > deployments/testnet.json <<J
{
  "network": "sepolia+lasna",
  "rpc": "$SEPOLIA_RPC",
  "chainId": 11155111,
  "reactiveRpc": "$LASNA_RPC",
  "reactive": "$RSC",
  "vault": "$VAULT",
  "owner": "$WATCHED",
  "timeout": $TIMEOUT,
  "warn": $WARN,
  "explorer": "https://sepolia.etherscan.io",
  "reactiveExplorer": "https://lasna.reactscan.net",
  "txs": {
    "deployReactive": "$RSC_TX",
    "deployVault": "$VAULT_TX",
    "fundCallbacks": "$FUND_TX",
    "configure": "$CONF_TX"
  }
}
J
cp deployments/testnet.json web/config.json
echo "wrote deployments/testnet.json"
