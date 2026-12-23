# Encrypted workflow payloads

Temporal stores every workflow input, result, signal and query answer in its history. Here that
means report data: patient names, birth dates. Intake and the worker encrypt these **payloads**
before they leave the process, so the Temporal server and its database only ever hold ciphertext.

## Quick path

```bash
make encryption-key    # once per environment; make worker and make intake also run it
make worker intake
make test-encryption   # reads the history as Temporal stores it and finds no plain payload
```

## Who has the key

```
intake ──ciphertext──▶ Temporal server ◀──ciphertext── worker ◀──payloads to read── Temporal CLI
                       (stores only ciphertext)        (codec server on :8080)
```

| Program | Has the key | Why |
|---|---|---|
| Intake | Yes | The report is the input of the workflow it starts |
| Worker | Yes | It reads inputs and writes results |
| Temporal server and its Postgres | **No** | They only store and forward payloads |
| Temporal CLI, `make referral`, test scripts | No, they ask the codec server | Only programs we run see plain data |
| Temporal Web UI | No, your browser asks the codec server | See [Reading payloads in the Web UI](#reading-payloads-in-the-web-ui) |

The key is the Kubernetes Secret `payload-encryption`, created by `make encryption-key`. It never
goes into Git, and it is lost with the cluster: payloads encrypted with it can then no longer be
read. A real deployment keeps it in a secret manager.

## Reading payloads in the Web UI

`make temporal-ui` opens two port-forwards: the Web UI on http://localhost:8233 and the worker's codec
server on http://localhost:8888. The UI's server never decrypts anything. It tells your **browser**
where the codec server is, and the browser sends the encrypted payloads there itself:

```
Temporal server ──ciphertext──▶ Web UI in your browser ──POST /decode──▶ localhost:8888 (codec server)
                                     ◀───────────── plain payloads ──────────────┘
```

So plain data exists only in the worker and in your browser. Without the second port-forward the UI
shows "Payloads are encrypted. Run make temporal-ui to read them." instead of the data.

The browser treats a call from one address (`localhost:8233`) to another (`localhost:8888`) as
cross-origin. Before sending JSON, it asks the codec server for permission with an `OPTIONS`
request, the **preflight**. The worker allows exactly one address, `CODEC_ALLOWED_ORIGIN` in
`workflows/deploy/values.yaml`. A page from any other address gets 403, and so does a plain `POST`
that skips the preflight. Tools like the Temporal CLI send no `Origin` header and are not affected.

## How it works

A Temporal **payload** is bytes plus metadata, such as `encoding: json/plain`. Two layers turn values
into payloads:

| Layer | Turns | Runs |
|---|---|---|
| Payload converter | A value into a payload (JSON) | Also inside the workflow sandbox, so it must be deterministic |
| **Payload codec** | A payload into another payload: here, an encrypted one | Outside the sandbox, so it can use random numbers and keys |

`EncryptionCodec` in `workflows/src/encryption.ts` wraps the whole payload in AES-256-GCM and marks
it `encoding: binary/encrypted` with the ID of the key. Each payload gets a new random IV, so the
same value never looks the same twice. GCM also adds a tag that rejects any change to the ciphertext.

Intake has a copy in `services/intake-nest/src/encryption.ts`. Both decrypt the same example in
`workflows/test/fixtures/encrypted-payload.json`, which keeps the copies compatible.

## What stays readable

Encryption covers payloads only. These are stored as written, so they must never hold patient data:

- Workflow IDs (here `referral-<report ID>`), workflow and activity names, task queues
- Failure messages and stack traces
- Headers, such as the tracing context that links the spans of a report: only IDs

`make test-encryption` checks that the patient's name appears nowhere in the stored history, headers
included.

## Turning it on without breaking running workflows

Encryption changes the bytes of a payload, not the steps of a workflow. So, unlike a new step, it
needs no [patch](versioning.md). The order of the rollout matters, though:

1. **The worker first.** It decrypts payloads marked `binary/encrypted` and passes all others
   through, so a workflow started before the change, with plain payloads, still finishes.
2. **Intake second.** It only writes, so it may start encrypting once every worker can decrypt. Argo
   CD does this order by itself: the worker is in wave 2, intake in wave 3.

The worker also writes: its results are encrypted from its first task. While its own rolling update
runs, an old worker Pod may get a task with an encrypted payload. That task fails and is retried
until a new Pod takes it, a few seconds at most. A strict order would need a release that only
decrypts, then one that also encrypts. Here the retry is cheaper.

A [preview](../platform/previews.md) of a branch made before this change builds a worker without the
codec. It fails on every encrypted payload with `Unknown encoding: binary/encrypted`: rebase the
branch.

This is the same rule as [expand and contract](../database/expand-contract.md) for the database.

## Rotating the key

`ENCRYPTION_KEY_ID` names the key for new payloads. Every `ENCRYPTION_KEY_<id>` in the Secret can
still decrypt.

1. Add `ENCRYPTION_KEY_2` to the Secret and restart intake and the worker. They can now read both
   keys, but still write with key 1.
2. Set `ENCRYPTION_KEY_ID=2` and restart them again. New payloads use key 2.
3. Remove key 1 once no history holds payloads encrypted with it: when every workflow started before
   step 2 has closed and the namespace's retention, 3 days here, has passed.

Removing a key too early makes those histories unreadable: the worker fails with
`No encryption key "1": it was removed too early`.

## Limits of this version

- Plain payloads are still accepted when reading, so that older workflows finish. Someone able to
  write to Temporal's database could slip one in. Once the last plain workflow is gone, a strict
  mode that rejects them would close this.
- The codec server answers anyone who can reach the worker's port inside the cluster. A real
  deployment would allow only the Temporal CLI and the Web UI, with a NetworkPolicy and a login.
- Anyone who can open the two port-forwards can read every payload. A real deployment would put
  the Web UI behind a login and have the codec server check the user's token
  (`TEMPORAL_CODEC_PASS_ACCESS_TOKEN`).
