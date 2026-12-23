# ACP set model: implementation context

## Task

Support model changes on an existing `freehand acp` session. Follow `2026-12-23-acp-set-model.md` one chunk at a time.
This is a planning handoff, not an implementation. Base: `main` at `2c400fc4216c3158aea669d69f35eac41b731972`.

## Current behavior

`cli.cmd_acp` sends process overrides to `acp.run`. Only `session/new` passes them to `session.create`.
Load uses the saved config, replays history and returns `{}`. Both setters currently get method not found.

## Target behavior

Select B in one session. The next provider request and a reloaded session use B. Other sessions and defaults stay
on A. Return both SDK `models` and stable `configOptions` when a current ID exists. Reject switches while active.

## Architecture decision

Keep wire validation and ordered offered IDs in `Conversation`. Read the selection from `ctl.agent.cfg` and persist
through the controller. Share only the existing controller session-write block. Keep defaults and pending work on the
existing `configure` path. Use the saved connection list plus current and successful direct custom IDs, no network.

## Start here

1. Read the plan, `AGENTS.md` and the current diff. No worktrees. Do not overwrite intervening edits.
2. `src/freehand/acp.py:148-203,244-366`: asynchronous prompt lifetime, synchronous replies, session map and replay.
3. `src/freehand/control.py:1282-1328`: separate application from default persistence, not a second switch engine.
4. `tests/test_acp.py:20-156,267-284`: `Peer`, restart, `FakeResponses` and exact load expectation.

## Key symbols

- `cli.py:954` `cmd_acp`; `acp.py:424` `run` reads frames serially. Do not block it on service discovery.
- `acp.py:32,87,102` `string`, `Conversation`, `update`; `Server.receive` owns error translation and request IDs.
- `control.py:803` `apply_pending` calls `configure` again. ACP must never place a model in this queue.
- Proposed: `Controller._apply_session_setting`, `Controller.set_session_model`, `Conversation.set_model`,
  `Conversation.config_options`. The direct method returns `{}`; the stable setter returns all config options.

## Reuse map

| Need | Existing path |
|---|---|
| Service-scoped choices | `connections.py:209` `saved_models(cfg)` checks profile identity and gateway |
| Routing and model parameters | `session.py:200,270` `gateway_route`, `model_changes` |
| Transcript conversion | `runtime/agent.py:947` `Agent.switch_api` |
| Cross-process exclusion | `runtime/agent.py:1735` `Agent._session_lock`, `SessionBusy`, `Agent.sync` |
| Session save | `control.py:1318-1324` atomic JSON update, in-memory update and `mine` |
| Regression evidence | `tests/test_server.py:393,1140` gateway and web pending settings |

## Chunk checklist

- [ ] 1 Direct switch: session-only controller writes, `session/set_model`, new/load `models`, replay check, A+B.
- [ ] 2 Stable picker: `configOptions`, `session/set_config_option`, direct change notification, docs, A+B+C.

## Scout notes

Direct inspection only. No `delegate` tool or local `prompts/delegate.md` was available. No background scout ran.
The [ACP v1 selector spec](https://agentclientprotocol.com/protocol/v1/session-config-options) requires an advertised
select value and a complete option list in the reply. [SDK 0.8.1](https://pypi.org/project/agent-client-protocol/0.8.1/)
`acp/schema.py` marks `models` unstable. Its client has `set_session_model` and `set_config_option`.
`Peer.new` returns only the ID. Use `Peer.request` to inspect metadata. `tests/test_acp.py:279` expects exactly `{}`.
`session.py:303` can update the active default. `ui.py:3230` can fetch remotely. Neither belongs on the ACP set path.

## Do not

Do not touch runtime, prompt, CLI, provider, MCP or UI behavior. No SDK dependency, global config writes, real model
calls, provider details in replies, worktrees or new test files. Do not extend tests without explicit permission.
Only fix the exact load assertion if the new response breaks it. Preserve all replay assertions.

## Scope boundaries

Only the model within this session's existing connection. Keep modes, reasoning controls, discovery, connection
changes, session deletion, pre-session configuration, v2 and changes during generation out of scope.

## Open questions

Which editor and protocol path should get real-client acceptance? Are additional permanent subprocess tests
explicitly authorized? Until then use inline checks and existing tests. Neither question changes the wire design.

## Residual risks

A select-only editor needs saved alternatives. A custom ID may fail at prompt time. Cross-API conversion can omit
reasoning and is not atomic with the config write. A client can render both selectors. Do not claim editor support
based on the SDK smoke alone.

## Verification quick ref

A. Run these existing checks:

```bash
uv run pyflakes src tests .github/scripts
uv run pytest -q tests/test_acp.py tests/test_connections.py tests/test_saved_model_lists.py
uv run pytest -q tests/test_server.py -k 'another_api_serves or model_and_effort_chosen'
```

B. Inline isolated `Peer` and fake-provider flow: direct switch, actual request body, two sessions, unchanged defaults,
restart/load, no-op, malformed, external lock, busy/cancel/retry and gateway conversion. See the plan for assertions.

C. Inline stable setter with A/B, verify response and actual request, direct switch refresh, negative and list cases.
Also run `uv run --no-sync --with agent-client-protocol==0.8.1 python tests/acp_sdk_smoke.py` for compatibility.
Record actual command results. No application tests ran during planning.
