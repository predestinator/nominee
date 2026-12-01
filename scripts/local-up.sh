#!/usr/bin/env bash
# Local stack: anvil + mock Reactive system contract + vault + reactive contract.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.foundry/bin"

RPC=http://127.0.0.1:8545
TIMEOUT=${TIMEOUT:-60}
WARN=${WARN:-25}
CRON100=0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70
# Anvil's public dev accounts.
DEPLOYER_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
OWNER_KEY=0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d
OWNER=0x70997970C51812dc3A010C7d01b50e0d17dc79C8
NOMINEE_A=0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC
NOMINEE_B=0x90F79bf6EB2c4f870365E785982E1f101E93b906

pkill -f "anvil --port 8545" 2>/dev/null || true
nohup anvil --port 8545 --block-time 1 --silent >/dev/null 2>&1 &
sleep 2

forge build -q
cast rpc --rpc-url $RPC anvil_setCode 0x8888888888888888888888888888888888888888 \
  "$(jq -r .deployedBytecode.object out/MockReactive.sol/MockSystem.json)" >/dev/null

create() { forge create --json --broadcast --rpc-url $RPC --private-key "$1" "${@:2}" 2>/dev/null | grep -o "\"deployedTo\": *\"0x[0-9a-fA-F]*" | grep -o "0x[0-9a-fA-F]*"; }

PROXY=$(create $DEPLOYER_KEY test/mocks/MockReactive.sol:MockProxy)
RSC=$(create $DEPLOYER_KEY src/NomineeReactive.sol:NomineeReactive --constructor-args $OWNER 31337 $CRON100 $TIMEOUT $WARN)
VAULT=$(create $DEPLOYER_KEY src/NomineeVault.sol:NomineeVault --constructor-args $PROXY $RSC $OWNER "[$NOMINEE_A,$NOMINEE_B]" "[6000,4000]")
TOKEN=$(create $DEPLOYER_KEY test/mocks/TestToken.sol:TestToken)

send() { cast send -q --rpc-url $RPC --private-key "$@"; }
send $DEPLOYER_KEY $RSC "configure(address)" $VAULT
send $DEPLOYER_KEY $TOKEN "mint(address,uint256)" $VAULT 2500000000
send $DEPLOYER_KEY $TOKEN "mint(address,uint256)" $OWNER 1000000000
send $OWNER_KEY $VAULT "addToken(address)" $TOKEN
send $OWNER_KEY $VAULT --value 3ether

cat > deployments/local.json <<J
{
  "network": "anvil",
  "rpc": "$RPC",
  "chainId": 31337,
  "reactiveRpc": "$RPC",
  "reactive": "$RSC",
  "vault": "$VAULT",
  "proxy": "$PROXY",
  "token": "$TOKEN",
  "owner": "$OWNER",
  "timeout": $TIMEOUT,
  "warn": $WARN
}
J
cp deployments/local.json web/config.local.json
echo "vault $VAULT  reactive $RSC  token $TOKEN"
