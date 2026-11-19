# Demo modes: live testnet vs fork simulation

## Important premise check

Artemis does **not** only work on a fork. UniPerp itself is deployed and live on
Unichain Sepolia (chain 1301), and the fork test reads that live venue state.
We used a fork because we had not deployed the Artemis contracts and the UniPerp
MockUSDC is owner-minted, not available from a faucet.

**Mode A (recommended, live):** deploy Artemis contracts to Unichain Sepolia,
have the UniPerp MockUSDC owner mint test USDC to the demo wallets, and fill
`frontend/.env.local`. The frontend then sends real transactions. No fork, no
backend process, and no browser-exposed privileged key. This is the only mode
that satisfies the plan's live acceptance criteria.

**Mode B (fork simulation):** useful for deterministic demo runs before
deployment, or to replay an interesting market state. It is labelled simulation
and is not live evidence.

## How a fork demo actually works

A browser cannot run Foundry or Anvil. The frontend can only read an RPC and ask
a wallet to sign. A fork demo therefore needs three pieces outside the browser:

1. **Fork node:** `anvil --fork-url https://sepolia.unichain.org --fork-block-number <pinned> --chain-id 1301 --port 8545`.
   Pin the block so the demo is reproducible.
2. **Deployment + orchestration:** deploy the Artemis contracts to that fork with
   a Foundry script, then run a scripted sequence (enroll → activate → arm
   coverage → hedge → close → settle → redeem) using viem and Anvil's funded
   keys. If MockUSDC minting is needed, impersonate its owner on the fork only.
   The script writes real transactions and events into the fork; the frontend
   reads those events from the fork RPC.
3. **Frontend configuration:** point `NEXT_PUBLIC_RPC_URL` at the fork RPC, set
   the addresses from the fork deployment, and set `NEXT_PUBLIC_DEPLOYMENT_BLOCK`
   to the fork deployment block for bounded log reads. Add
   `NEXT_PUBLIC_DEMO_FIXTURES=1` so every affected view is visibly labelled.

Privy does not give the demo an Anvil private key. For Mode B use an injected
wallet loaded with an Anvil test key, or a Privy wallet only if you configure an
Anvil custom chain in Privy and fund that address. Never put an Anvil key in
frontend environment variables or commit it.

If the *deployed* (static-hosted) frontend must display a local fork, Anvil's
RPC must be reachable from the browser — normally via a temporary tunnel. Expose
a read-only proxy, bind the tunnel to a single demo session, and shut it down
afterwards. This is a demo convenience, not part of the production system.

## Status

The fork lifecycle itself is already verified by
`contracts/test/UniPerpFeasibility.fork.t.sol` (run with
`RUN_UNIPERP_FORK_TEST=true ./scripts/verify.sh`). The deployment-to-fork script
and the viem orchestrator are not written yet; they are the remaining work for
Mode B.
