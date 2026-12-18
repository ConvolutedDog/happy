import { AcknowledgedEvent, AbortRpcParams, JsonRecord, JsonValue, PermissionDecision, PermissionRpcParams, RpcAck, RpcCall, RpcRouteRequest, RpcRouteResponse, VersionedState, UpdateStateAck, UpdateSessionParams, UpdateAgentStateParams } from './Types';
import { booleanField, enumField, integerField, numberField, objectValue, optionalObject, optionalStrings, optionalString, own, stringField } from './Json';
import { WireError } from './Types';
import { omitUndefined } from './JsonObject';

export const ABORT_REASON: string = "The user doesn't want to proceed with this tool use. The tool use was rejected (eg. if it was a file edit, the new_string was NOT written to the file). STOP what you are doing and wait for the user to tell you how to proceed.";
export const RPC_ACK_TIMEOUT_MS: number = 50000;

/** Server routes the qualification to the daemon; params are sealed by the caller. */
export function rpcMethod(sessionId: string, method: string): string { return sessionId + ':' + method; }
export function rpcCall(sessionId: string, method: string, sealedParams: string): RpcCall {
  return { method: rpcMethod(sessionId, method), params: sealedParams };
}

/** The wire uses allowTools, while completedRequests accepts allowedTools/allowTools. */
export function permissionParams(id: string, approved: boolean, mode?: string, allowedTools?: string[], decision?: PermissionDecision, updatedInput?: JsonRecord): PermissionRpcParams {
  const updatedInputCopy: JsonRecord | undefined = updatedInput === undefined ? undefined : objectValue(updatedInput, '$');
  return { id, approved, mode, allowTools: allowedTools, decision, updatedInput: updatedInputCopy } as PermissionRpcParams;
}
export function permissionMethod(sessionId: string): string { return rpcMethod(sessionId, 'permission'); }
export function abortMethod(sessionId: string): string { return rpcMethod(sessionId, 'abort'); }
export function abortParams(isRig: boolean): AbortRpcParams | JsonRecord { return isRig ? {} : { reason: ABORT_REASON }; }

/** Preserve opaque RPC results (including absent/null/false) and any server error text. */
export function parseRpcAck(input: JsonValue, path: string = '$'): RpcAck {
  const row: JsonRecord = objectValue(input, path);
  const ok: boolean = booleanField(row, 'ok', path);
  const result: JsonValue | undefined = own(row, 'result');
  const error: string | undefined = own(row, 'error') === undefined ? undefined : stringField(row, 'error', path);
  const ack: RpcAck = { ok, result, error };
  return omitUndefined(ack);
}

/** Leave handler-specific bodies (success, error, version-mismatch, ...) available to the caller. */
export function parseAcknowledgedEvent(input: JsonValue, path: string = '$'): AcknowledgedEvent {
  if (input === null || typeof input !== 'object' || Array.isArray(input)) throw new WireError(path, 'expected object');
  return objectValue(input, path);
}

/** Validate an unencrypted permission command; callers seal the result before sending. */
export function parsePermissionRpcParams(input: JsonValue, path: string = '$'): PermissionRpcParams {
  const row: JsonRecord = objectValue(input, path);
  const id: string = stringField(row, 'id', path);
  const approved: boolean = booleanField(row, 'approved', path);
  const mode: string | undefined = optionalString(row, 'mode', path) ?? undefined;
  const allowTools: string[] | null | undefined = optionalStrings(row, 'allowTools', path, true);
  let decision: PermissionDecision | undefined = undefined;
  if (own(row, 'decision') !== undefined) {
    const value: string = enumField(row, 'decision', path, ['approved', 'approved_for_session', 'denied', 'abort']);
    if (value === 'approved') decision = 'approved';
    else if (value === 'approved_for_session') decision = 'approved_for_session';
    else if (value === 'denied') decision = 'denied';
    else decision = 'abort';
  }
  const updatedInput: JsonRecord | null | undefined = optionalObject(row, 'updatedInput', path, true);
  return { id, approved, mode, allowTools: allowTools === null ? undefined : allowTools, decision, updatedInput: updatedInput === null ? undefined : updatedInput };
}

/** Inbound daemon 'rpc-call' and server-forwarded 'rpc-request' share {method,params}. */
export function parseRpcRouteRequest(eventName: string, input: JsonValue, path: string = '$'): RpcRouteRequest {
  if (eventName !== 'rpc-call' && eventName !== 'rpc-request') throw new WireError(path, 'expected inbound rpc event');
  const row: JsonRecord = objectValue(input, path);
  const method: string = stringField(row, 'method', path);
  if (method.length === 0) throw new WireError(path + '.method', 'expected method');
  return { event: eventName, method, params: own(row, 'params') };
}

/** Inbound room rpc-registered/unregistered/error events; do not confuse with daemon call acks. */
export function parseRpcRouteResponse(eventName: string, input: JsonValue, path: string = '$'): RpcRouteResponse {
  if (eventName !== 'rpc-registered' && eventName !== 'rpc-unregistered' && eventName !== 'rpc-error') throw new WireError(path, 'expected RPC room event');
  const row: JsonRecord = objectValue(input, path);
  if (eventName === 'rpc-error') {
    const type: string = enumField(row, 'type', path, ['register', 'unregister']);
    const errorType: 'register' | 'unregister' = type === 'register' ? 'register' : 'unregister';
    return { event: eventName, type: errorType, errorType, error: stringField(row, 'error', path) };
  }
  return { event: eventName, method: stringField(row, 'method', path) };
}

/** Native update-metadata request; expectedVersion is the server's persisted version. */
export function parseUpdateSessionParams(input: JsonValue, path: string = '$'): UpdateSessionParams {
  const row: JsonRecord = objectValue(input, path);
  return { sid: stringField(row, 'sid', path), expectedVersion: integerField(row, 'expectedVersion', path), metadata: stringField(row, 'metadata', path) };
}

/** Null agentState is an explicit clear; encrypted strings are passed through unchanged. */
export function parseUpdateAgentStateParams(input: JsonValue, path: string = '$'): UpdateAgentStateParams {
  const row: JsonRecord = objectValue(input, path);
  const agentState: string | null | undefined = optionalString(row, 'agentState', path, true);
  if (agentState === undefined) throw new WireError(path + '.agentState', 'expected string or null');
  return { sid: stringField(row, 'sid', path), expectedVersion: integerField(row, 'expectedVersion', path), agentState };
}

/** Both update-metadata and update-state responses; mismatch body is nullable agent state. */
export function parseUpdateStateAck(input: JsonValue, path: string = '$'): UpdateStateAck {
  const row: JsonRecord = objectValue(input, path);
  const result: string = enumField(row, 'result', path, ['success', 'version-mismatch', 'error']);
  if (result === 'error') {
    const message: string | null | undefined = optionalString(row, 'message', path);
    if (message === null) throw new WireError(path + '.message', 'expected string');
    return { result: 'error', message };
  }
  const version: number = integerField(row, 'version', path);
  if (result === 'success') {
    if (own(row, 'metadata') !== undefined) return { result: 'success', version, metadata: stringField(row, 'metadata', path) };
    return { result: 'success', version, agentState: optionalString(row, 'agentState', path, true) ?? null };
  }
  if (own(row, 'metadata') !== undefined) return { result: 'version-mismatch', version, metadata: stringField(row, 'metadata', path) };
  return { result: 'version-mismatch', version, agentState: optionalString(row, 'agentState', path, true) ?? null };
}

export function parseVersionedState(input: JsonValue, path: string = '$'): VersionedState {
  const row: JsonRecord = objectValue(input, path);
  return { version: numberField(row, 'version', path), value: optionalString(row, 'value', path, true) };
}
