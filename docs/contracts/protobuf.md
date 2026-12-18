# Protobuf contracts

The files in `proto/` define how services talk to each other. CI rejects a change that would break a
service already using them.

## Quick path

```bash
make contracts        # lint, then compare with main
make test-contracts   # show that breaking changes are rejected
```

## Why field numbers matter

Protobuf does not send field names. It sends numbers:

```protobuf
string primary_site = 3;   // the message contains "3", never "primary_site"
```

If `primary_site` moved to number 9, an older client would keep sending 3. The server would see an
empty `primary_site` and an unknown field, with no error.

## An example of a rejected change

Changing `primary_site = 3` to `primary_site = 9` gives:

```
intake.proto:27:1:Previously present field "3" with name "primary_site" on message "Report" was deleted.
```

## What is safe

| Change | Result |
|---|---|
| Add a field with a new number | Safe. Old readers ignore it. |
| Add a method | Safe |
| Change a field number or type | Breaks messages already in use |
| Rename a field | Messages still work, but generated code and JSON break |
| Remove a field | Rejected here. In general, reserve its number so nobody reuses it. |

This repository uses buf's strictest category, `FILE`, so anything that breaks generated code is
rejected too.

## When a breaking change is necessary

Create `referrals.intake.v2` next to `v1`. Serve both, move the clients one by one, then remove `v1`.
That is why the version is part of the package name.

## Required fields

Protobuf has no required fields: a missing string arrives as an empty one. The comments say what is
required, and the service has to check it.
