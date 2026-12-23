# Set the model in an ACP session

## Scope

Estimate: +90 / -10 lines, net +80, slightly more complex. Two `/implement` turns. No new dependencies.

- **Current:** `freehand --model A acp` starts new sessions on A. Load restores the saved model. Editors get no
  model choices, and both model setters fail with `-32601` before FreeHand looks up the session.
- **Target:** An editor can select B on an open session, send the next prompt to B, and reload on B after restart.
  Another session and the default for new sessions stay on A. No prompt or restart is needed to apply a selection.

## Assumptions / unknowns / risks

- Interpret "ACP set model" as the literal `session/set_model` request plus the stable ACP v1 model selector.
  The target editor and which method it sends are unknown. Verify actual client support before claiming it.
- Use local choices only. Without a matching saved model list, a select-only client sees just the current model.
  Save more IDs on the connection and reload to offer alternatives. Direct `modelId` requests can name custom IDs.
- Accept changes between turns. A client that sends a change during generation must retry once the prompt resolves.
  This is a FreeHand policy, not an ACP requirement. No live discovery, queued switches or new global defaults.

## Executive snapshot

**Decision: one session-only controller operation, two ACP representations.** `Conversation` owns the list of
IDs it advertised. `Controller` owns applying a selection. Its `agent.cfg` is the current value and the session's
`config.json` persists it. The editor owns the picker. No new provider, model registry or client UI.

Why: `Controller.configure("model", value)` already handles gateway conversion and per-model options, but it
also queues changes when busy and can write the active connection's default via `session.save_session_setting`.
Calling it unchanged would let an editor change future sessions. Writing only `cfg["model"]` skips routing and limits.

## What

Use [ACP v1 session config options][spec] for the stable selector. The [pinned Python SDK 0.8.1][sdk] also defines
`SessionModelState` and `SetSessionModelRequest` but marks `models` unstable. Treat that path as compatibility.

| Request | Input beyond session ID | Successful result |
|---|---|---|
| `session/new` | Existing setup, no session ID | `sessionId`, `models`, `configOptions` |
| `session/load` | Existing setup | `models`, `configOptions` after replay |
| `session/set_model` | `modelId: "B"` | `{}` |
| `session/set_config_option` | `configId: "model", value: "B"` | Complete `configOptions` |

Example fields for a session on A with choices A and B:

```json
{
  "models": {
    "currentModelId": "A",
    "availableModels": [{"modelId": "A", "name": "A"}, {"modelId": "B", "name": "B"}]
  },
  "configOptions": [{
    "id": "model", "name": "Model", "category": "model", "type": "select", "currentValue": "A",
    "options": [{"value": "A", "name": "A"}, {"value": "B", "name": "B"}]
  }]
}
```

## How

1. Extract the session-write portion of `Controller.configure` from `self.suggestions.cancel()` through `self.mine()`
   into `_apply_session_setting(key, value)`. Keep validation, pending settings and default writes in `configure`.
   Add `Controller.set_session_model(model)` for idle, session-only writes through that same block.
2. In `Conversation`, snapshot `connections.saved_models(ctl.agent.cfg)` on open, preserving order and removing
   duplicates. Include the actual current ID if missing. Append a new custom ID only after a successful switch.
   Derive both response shapes from those IDs and the current `ctl.agent.cfg`, never a second selected-model field.
3. Keep `Server.dispatch` responsible for method routing and `sessionId` lookup. Both setters call
   `Conversation.set_model`. Responses stay synchronous through `Server.receive` and `finish`.
   Leave `initialize` unchanged. Select options need no new capability bit.
4. Do not call `ui.offered_models` on the stdio reader. It can fetch over the network and stall cancellation in
   unrelated sessions. `session.models_cache()` mixes providers, so it cannot identify the session's choices.

## Flow

1. **Open:** `cmd_acp` passes overrides to `acp.run`. `Server.open` creates or loads the controller and binds MCP.
   Load replays history first. Return the actual session selection, not the current global settings.
2. **Select:** Resolve an open session and validate strings with `acp.string`. For the stable select require
   `configId == "model"`, absent or `"select"` type, and an advertised `value`. For direct `modelId`, accept a
   nonblank custom ID like terminal `/model`. Never parse prompt text as a setter.
3. **Apply:** Check `Conversation.active` under its lock, then release it before taking the controller lock.
   Reject busy or externally locked sessions. An idle repeat of the current ID succeeds without a write.
   Otherwise apply routing, transcript conversion when required, model limits and effort, then persist and reply.
4. **Refresh:** Return the full selector on a stable set. For a changed direct set, send one `session/update` via
   `Conversation.update(sessionUpdate="config_option_update", configOptions=...)` to refresh the stable selector.
   No duplicate update for a stable reply, a failed change or a no-op.
5. **Continue:** `Conversation.prompt` still checks credentials. `Controller.send` uses the selected model.
   A later selection replaces it. Switching back selects A again. There is no unset, delete or reset RPC.
6. **Cancel or fail:** `session/cancel` affects a prompt only. Wait for its terminal response before retrying a
   switch. Invalid or busy requests must not mutate the selection or queue work. Provider availability is checked
   by the next prompt, not by a model request during selection.

### Current

```mermaid
flowchart TD
    C[ACP client] --> R[acp.py Server.receive and Server.dispatch]
    R -->|session/new or session/load| O[acp.py Server.open]
    O --> D[session.py create or saved config.json]
    D --> K[control.py Controller and Agent.start]
    K --> U[New returns sessionId only. Load replays and returns an empty object]
    R -->|either setter| E[RpcError -32601]
    R -->|session/prompt| P[acp.py Conversation.prompt]
    P --> S[control.py Controller.send with original model]
```

### Target

```mermaid
flowchart TD
    C[ACP client] --> R[acp.py Server.dispatch]
    R -->|new or load| O[Server.open and Conversation.replay on load]
    O --> L[connections.py saved_models plus agent.cfg model]
    L --> M[acp.py Conversation builds models and configOptions]
    M --> C
    R -->|set_model or set_config_option| V[acp.py Conversation.set_model]
    V -->|invalid or active| E[Server.receive returns sanitized RPC error]
    V -->|valid| K[control.py Controller.set_session_model]
    K --> A[Controller._apply_session_setting]
    A --> G[session.py gateway_route and runtime/agent.py Agent.switch_api if needed]
    G --> W[session.py model_changes and atomic session config write]
    W --> F[acp.py Conversation.update when needed and Server.finish]
    F --> C
    R -->|next prompt| P[Conversation.prompt to Controller.send to Agent.submit on B]
```

## Files

Paths link to the pre-change `main` lines. New symbols are proposed, not implemented.

| Path | Action | Symbols | Why |
|---|---|---|---|
| [src/freehand/acp.py:L286][acp] | Edit | `Server.dispatch`, `open`, `Conversation` | Wire both setters and state |
| [src/freehand/control.py:L1282][ctl] | Edit | `configure`, `set_session_model` | Share writes, skip defaults |
| [tests/test_acp.py:L279][test] | Fix breakage | Long replay test | Load no longer returns `{}` |
| [docs/acp.md:L26][doc] | Edit | Setup, supported methods | Replace the no-selector claim |
| [src/freehand/connections.py:L209][conn] | Read | `saved_models` | Match the original service |
| [src/freehand/session.py:L270][session] | Read | `model_changes`, `save_session_setting` | Limits vs defaults |
| [src/freehand/runtime/agent.py:L947][agent] | Read | `switch_api`, `_session_lock` | Conversion and exclusion |

### Reuse

- `acp.string`, `RpcError`, `Server.sessions`, `Conversation.update`, `Server.receive` and `Server.finish`.
- `session.gateway_route`, `Agent.switch_api`, `session.model_changes`, `session._atomic_write_json`, `Controller.mine`.
- `Peer.request`, `Peer.send`, `Peer.response`, `Peer.prompt`, `updates` and `FakeResponses.requests` for offline proof.

### Read first

1. [src/freehand/acp.py:L148][prompt] through `Server.open`: active lifetime, cancellation, replay, request IDs.
2. [src/freehand/control.py:L1282][ctl] and [src/freehand/session.py:L303][defaults]: the default write boundary.
3. [tests/test_acp.py:L131][reload] and [tests/acp_sdk_smoke.py:L35][smoke]: subprocess and SDK flows.

## Chunks

One row per `/implement` turn. Verification keys are below.

| # | Title | Goal | Files | Symbols | Verify | Depends |
|---|---|---|---|---|---|---|
| 1 | Direct | Reload B | [ACP][acp], [control][ctl], [replay][test] | `set_session_model`, `open` | A, B | None |
| 2 | Picker | Select B via v1 | [ACP][acp], [docs][doc] | `dispatch`, `config_options`, `update` | A, B, C | 1 |

## Implementation steps

1. **Direct switch.** Extract `_apply_session_setting`. In `set_session_model`, hold `Controller.lock`, reject
   `busy`, then use `agent._session_lock()` and `agent.sync()` before a change. Map `SessionBusy` to `ControlError`.
   Do not use a check-only lock probe. Add `session/set_model` before the prompt fallback and return `{}`.
   Expose `models` on new/load. Once the existing replay assertion fails, replace only its `== {}` expectation
   with a check of the returned current model against the saved session. Keep every replay assertion intact.
2. **Stable picker.** Add `Conversation.config_options()` and use it on both open results, the stable setter reply
   and direct-change updates. Share the ID list and mutation path from chunk 1. Document both wire formats,
   saved-list setup, custom IDs, retry-after-idle behavior and session-only persistence. Keep modes unsupported.

## TODO

1. [ ] Implement and verify direct `session/set_model`, model state and session-only persistence.
2. [ ] Implement and verify the stable model selector, cross-method refresh and ACP documentation.

## Edge cases / security concerns

- Missing current model is possible on a Chat connection. Omit both optional fields until a direct set supplies an
  ID. Never invent a default, send `null` as a select value or silently pick the first saved entry.
- Unknown session, malformed or blank ID, invalid select value or config ID: `-32602`. Busy or unavailable: `-32000`.
  Keep unrelated methods at `-32601`, unexpected failures at `-32603`, and existing notification handling intact.
- Return ID/name pairs only. Never serialize connection settings, keys, endpoints, provider exceptions or MCP data.
  Switching APIs can drop prior reasoning. Existing transcript conversion and config writes are not one transaction.
- Do not change CLI/web defaults, provider implementations, prompts, tools, MCP bindings, history replay or ACP v2.

## Verification / tests

Future implementation only. No new or extended test files without explicit permission. The broken exact-result
assertion is the only planned test edit. Use inline offline subprocess checks for new behavior, not a saved script.

**A. Existing checks**

```bash
uv run pyflakes src tests .github/scripts
uv run pytest -q tests/test_acp.py tests/test_connections.py tests/test_saved_model_lists.py
uv run pytest -q tests/test_server.py -k 'another_api_serves or model_and_effort_chosen'
```

**B. Direct path.** Use a temporary `FREEHAND_HOME`, `Peer` and `FakeResponses`. Start two sessions on A. Set one
to B, assert `{}`, no provider call, unchanged global settings and per-model options on disk. Prompt both and
inspect the actual request models B and A. Restart, load the first ID and confirm B in metadata and the next request.
Check custom IDs, repeat selection, invalid input, an external lock, busy rejection, cancel and retry. Exercise a
gateway switch with `FakeAnthropic` as in [tests/test_server.py:L393][gateway] and verify prior text survives.

**C. Stable path.** Seed a matching saved list A/B. Compare both representations on new/load. Select B, verify
the full response and the actual next request. Switch back by direct ID and verify one full selector update.
Check an unlisted select value, unknown config ID, no list, changed connection identity and missing current ID.
Run the existing SDK smoke for backward compatibility; it does not exercise either setter by itself.

```bash
uv run --no-sync --with agent-client-protocol==0.8.1 python tests/acp_sdk_smoke.py
```

## Success criteria

- Both requests switch the same open session. The next offline provider payload and a restarted session agree.
- No setting leaks to another session or profile. Invalid and busy changes leave no pending switch.
- Existing streaming, cancellation, MCP, replay and web model-switch checks pass. No real provider API is called.

[spec]: https://agentclientprotocol.com/protocol/v1/session-config-options
[sdk]: https://pypi.org/project/agent-client-protocol/0.8.1/
[acp]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/acp.py#L286
[ctl]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/control.py#L1282
[test]: https://github.com/dinhmai74/FreeHand/blob/main/tests/test_acp.py#L279
[doc]: https://github.com/dinhmai74/FreeHand/blob/main/docs/acp.md#L26
[conn]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/connections.py#L209
[session]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/session.py#L270
[agent]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/runtime/agent.py#L947
[prompt]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/acp.py#L148
[defaults]: https://github.com/dinhmai74/FreeHand/blob/main/src/freehand/session.py#L303
[reload]: https://github.com/dinhmai74/FreeHand/blob/main/tests/test_acp.py#L131
[smoke]: https://github.com/dinhmai74/FreeHand/blob/main/tests/acp_sdk_smoke.py#L35
[gateway]: https://github.com/dinhmai74/FreeHand/blob/main/tests/test_server.py#L393
