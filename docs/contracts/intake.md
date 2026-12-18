# Intake service

Intake receives a pathology report over gRPC, checks it and starts the import workflow. It answers as
soon as the workflow is recorded, without waiting for the import.

## Quick path

```bash
make postgres
make temporal
make worker
make router
make intake
make test-intake    # needs grpcurl
```

Send a report yourself, with `kubectl --context kind-paved-road -n dev port-forward service/intake 50051`
running in another terminal:

```bash
grpcurl -plaintext -import-path proto -proto referrals/intake/v1/intake.proto -d '{
  "report": {
    "reportId": "R-100", "primarySite": "Breast", "text": "Synthetic report",
    "patient": {"familyName": "Example", "givenName": "Ada", "birthDate": "1970-01-01"}
  }
}' localhost:50051 referrals.intake.v1.IntakeService/SubmitReport
```

## Answers

| Situation | Answer | Should the sender retry? |
|---|---|---|
| New report | `workflowId` and `navigatorTeam` | No |
| Same `report_id` again | Same `workflowId`, `alreadySubmitted: true` | No |
| The earlier import failed | Starts a new import | No |
| Missing or invalid data | `INVALID_ARGUMENT`, naming the field | Not without fixing it |
| Temporal is down | `UNAVAILABLE` after at most 5 seconds | Yes |

Error messages name the field but never repeat its value, so patient data does not reach logs.

## Why retrying is safe

The workflow ID is built from the report ID, and Temporal allows only one workflow per ID. Intake
needs no database of its own to detect a repeat.

If the answer to the first call is lost, the sender cannot know whether the report arrived. It can
simply send it again.

The report ID alone decides what counts as a repeat. Sending different content under an ID that was
already used does not update the first report.

## Choosing the team

Intake asks the [router](router.md) which navigator team should follow up. If the router does not
answer within a second, the referral goes to the `general` team and the import continues.

## Types come from the contract

`src/generated/` is created from `proto/` by `make generate`. CI regenerates it and fails if the
result differs, so the code and the contract cannot drift apart.

Protobuf cannot express rules such as "required" or "a real date". Those checks are in
`src/validate.ts`.

## Limits

- There is no authentication or TLS. The service is only reachable inside the cluster.
- The workflow name and task queue are written in both intake and the worker. A mismatch would leave
  workflows waiting, which `make test-intake` would catch.
