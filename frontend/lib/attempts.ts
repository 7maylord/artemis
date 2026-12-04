import { parseAbiItem } from "viem";
import type { AbiEvent, Address } from "viem";
import { getLasnaClient, getPublicClient } from "./client";
import { addresses, deploymentBlock, EXPLORER } from "./config";
import {
  adapterAbi,
  callbackAbi,
  hookSignalAbi,
  reactiveAbi,
} from "./abis";

export type Attempt = {
  requestId: bigint;
  signalId: bigint;
  epochId: bigint;
  targetWad: bigint | null;
  confirmedWad: bigint | null;
  unhedgedAtSignal: bigint | null;
  unhedgedAtConfirmation: bigint | null;
  criticalDrift: boolean;
  originTime: bigint | null;
  reactTime: bigint | null;
  callbackTime: bigint | null;
  confirmedTime: bigint | null;
  originTx: string | null;
  callbackTx: string | null;
  confirmedTx: string | null;
};

const eventOf = (signature: string) => parseAbiItem(signature) as AbiEvent;

const requestEvent = eventOf(
  "event ExposureRequested(uint64 indexed requestId, uint64 epochId, int256 targetExposureWad, uint256 collateralDelta, uint256 minPriceWad, uint256 maxPriceWad, uint64 expiry)",
);
const confirmedEvent = eventOf(
  "event ExposureConfirmed(uint64 indexed requestId, int256 confirmedExposureWad)",
);

async function readBounded(
  address: Address | null,
  event: AbiEvent,
  from: bigint,
  to: bigint,
  lasna = false,
) {
  if (!address) return [] as Array<Record<string, unknown> & { transactionHash: `0x${string}` }>;
  const client = lasna ? getLasnaClient() : getPublicClient();
  const chunk = BigInt(1_000);
  const all: Array<Record<string, unknown> & { transactionHash: `0x${string}` }> = [];
  let cursor = from;
  for (let i = 0; i < 4 && cursor <= to; i += 1) {
    const end = cursor + chunk - 1n > to ? to : cursor + chunk - 1n;
    try {
      const page = await client.getLogs({ address, event, fromBlock: cursor, toBlock: end });
      for (const log of page) all.push({ ...(log.args as Record<string, unknown>), transactionHash: log.transactionHash });
    } catch {
      break; // partial results are labelled in the UI
    }
    cursor = end + 1n;
  }
  return all;
}

export async function fetchAttempts(): Promise<Attempt[]> {
  const client = getPublicClient();
  const latest = await client.getBlockNumber();
  const lasnaClient = getLasnaClient();
  const lasnaLatest = await lasnaClient.getBlockNumber();
  // readBounded reads 4 x 1000-block chunks upward from `from`, so start so that the window ends at head
  // (newest events); starting at the deployment block would only ever show the oldest 4000 blocks.
  const window = 3_999n;
  const from = deploymentBlock > 0 && BigInt(deploymentBlock) > latest - window ? BigInt(deploymentBlock) : latest - window;

  const [signals, dispatched, settled, confirmed, relayed, requested] = await Promise.all([
    readBounded(addresses.hook, hookSignalAbi[0], from, latest),
    readBounded(addresses.callback, callbackAbi[0], from, latest),
    readBounded(addresses.callback, callbackAbi[1], from, latest),
    readBounded(addresses.adapter, confirmedEvent, from, latest),
    readBounded(addresses.reactive, reactiveAbi[0], lasnaLatest < window ? 0n : lasnaLatest - window, lasnaLatest, true),
    readBounded(addresses.adapter, requestEvent, from, latest),
  ]);

  const byRequest = new Map<bigint, Attempt>();
  const bySignal = new Map<bigint, Attempt>();
  const reactByDispatch = new Map<bigint, bigint>();

  const blank = (): Attempt => ({
    requestId: 0n,
    signalId: 0n,
    epochId: 0n,
    targetWad: null,
    confirmedWad: null,
    unhedgedAtSignal: null,
    unhedgedAtConfirmation: null,
    criticalDrift: false,
    originTime: null,
    reactTime: null,
    callbackTime: null,
    confirmedTime: null,
    originTx: null,
    callbackTx: null,
    confirmedTx: null,
  });

  for (const log of relayed) {
    reactByDispatch.set(BigInt(log.dispatchId as string), BigInt(log.requestTime as string));
  }

  for (const log of signals) {
    const signalId = BigInt(log.requestId as string);
    const a = bySignal.get(signalId) ?? blank();
    a.signalId = signalId;
    a.epochId = BigInt(log.epochId as string);
    a.targetWad = BigInt(log.targetWad as string);
    a.unhedgedAtSignal = BigInt(log.unhedgedWad as string);
    a.criticalDrift = Boolean(log.criticalDrift);
    a.originTime = BigInt(log.timestamp as string);
    a.originTx = log.transactionHash;
    bySignal.set(signalId, a);
  }

  const byDispatch = new Map<bigint, Attempt>();
  for (const log of dispatched) {
    const signalId = BigInt(log.signalId as string);
    const requestId = BigInt(log.requestId as string);
    const a = bySignal.get(signalId) ?? byRequest.get(requestId) ?? blank();
    a.signalId = signalId;
    a.requestId = requestId;
    a.epochId = BigInt(log.epochId as string);
    a.targetWad = BigInt(log.targetWad as string);
    a.unhedgedAtSignal = BigInt(log.unhedgedWad as string);
    a.criticalDrift = Boolean(log.criticalDrift);
    a.originTime = BigInt(log.observationTime as string);
    a.callbackTime = BigInt(log.dispatchTime as string);
    a.callbackTx = log.transactionHash;
    const dispatchId = BigInt(log.dispatchId as string);
    a.reactTime = reactByDispatch.get(dispatchId) ?? null;
    byDispatch.set(dispatchId, a);
    byRequest.set(requestId, a);
  }

  for (const log of confirmed) {
    const requestId = BigInt(log.requestId as string);
    const a = byRequest.get(requestId) ?? blank();
    a.requestId = requestId;
    a.confirmedWad = BigInt(log.confirmedExposureWad as string);
    a.confirmedTx = log.transactionHash;
    byRequest.set(requestId, a);
  }

  for (const log of settled) {
    const requestId = BigInt(log.requestId as string);
    const a = byRequest.get(requestId) ?? blank();
    a.requestId = requestId;
    a.confirmedWad = BigInt(log.confirmedWad as string);
    a.unhedgedAtConfirmation = BigInt(log.unhedgedAtConfirmation as string);
    a.confirmedTime = BigInt(log.settledTime as string);
    byRequest.set(requestId, a);
  }

  for (const log of requested) {
    const requestId = BigInt(log.requestId as string);
    const a = byRequest.get(requestId) ?? blank();
    a.requestId = requestId;
    if (a.targetWad === null) a.targetWad = BigInt(log.targetExposureWad as string);
    byRequest.set(requestId, a);
  }

  return [...byRequest.values()].sort((a, b) => Number(b.requestId - a.requestId));
}

export function explorerTx(hash: string | null): string {
  return hash ? `${EXPLORER}/tx/${hash}` : "";
}

export const attemptAbis = { adapterAbi, callbackAbi, hookSignalAbi, reactiveAbi };
