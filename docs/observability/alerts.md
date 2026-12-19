# What to do when an alert fires

## ReferralWorkerMissing

**What it means:** no worker has answered for one minute. Intake still accepts reports, but nothing
processes them. No report is lost: Temporal keeps them until a worker is back.

1. See what happened to the Pod:

   ```bash
   kubectl --context kind-paved-road -n dev get pods -l app.kubernetes.io/name=referral-worker
   kubectl --context kind-paved-road -n dev logs deployment/referral-worker --previous
   ```
2. Fix the cause:

   | You see | Do this |
   |---|---|
   | No Pod at all | `make worker` |
   | `CrashLoopBackOff` after a deploy | `helm --kube-context kind-paved-road -n dev rollback referral-worker` |
   | Errors about port 7233 | Temporal is down: check the Pods in the `temporal` namespace |
3. Check that "Workflows per minute" rises again. The waiting reports finish by themselves.

## IntakeFailing

**What it means:** more than 5% of calls failed on our side for one minute. Senders get `UNAVAILABLE`
and have to send the report again. That is safe, because a report ID is only processed once.

1. Read the reason:

   ```bash
   kubectl --context kind-paved-road -n dev logs -l app.kubernetes.io/name=intake --tail=50
   ```
2. The usual cause is Temporal, which intake needs to start a workflow:

   ```bash
   kubectl --context kind-paved-road -n temporal get pods
   ```
3. If Temporal is healthy and the failures began with a deploy, go back one version:

   ```bash
   helm --kube-context kind-paved-road -n dev rollback intake
   ```
