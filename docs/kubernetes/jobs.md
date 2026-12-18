# Jobs and CronJobs

A Deployment keeps a process running forever. A Job runs one until it finishes, and a CronJob creates
Jobs on a schedule.

## Quick path

```bash
make postgres
make jobs         # run the one-off Job and install the CronJob
make test-jobs    # check retries, cleanup and the schedule (about 1 minute)
```

Run the nightly cleanup now, without waiting for 03:00 UTC:

```bash
kubectl --context kind-paved-road -n dev create job cleanup-now --from=cronjob/delete-old-visits
```

## The examples

| Object | Work | File in `services/hello/jobs/` |
|---|---|---|
| Job | Adds an index to the visits table | `add-visits-index.yaml` |
| CronJob | Deletes visits older than 30 days | `delete-old-visits.yaml` |

## Retries

| Setting | Effect |
|---|---|
| `backoffLimit: 3` | Retries up to 3 times, waiting longer each time. That is 4 attempts in total. |
| `activeDeadlineSeconds` | Stops the whole Job after this time, retries included |
| `restartPolicy: Never` | Each attempt gets a new Pod, so the logs of failed attempts are kept |

**Write Jobs so that running twice is safe.** A Pod can finish its work and then fail before
Kubernetes records it, which triggers another attempt. `CREATE INDEX IF NOT EXISTS` and a `DELETE`
by age both give the same result the second time.

## Missed and overlapping schedules

| Situation | Setting | Result here |
|---|---|---|
| The previous run is still going | `concurrencyPolicy: Forbid` | The new run is skipped |
| The cluster was down at 03:00 | `startingDeadlineSeconds: 3600` | Runs if it is back by 04:00, otherwise waits for the next night |
| The cluster is in another time zone | `timeZone: Etc/UTC` | The schedule does not move |

## Cleanup

`ttlSecondsAfterFinished` deletes a finished Job and its Pods. Without it, a Job you create by hand
stays until someone deletes it. CronJobs also keep only the last 3 successful and 3 failed Jobs.

## When a CronJob is not enough

A CronJob knows whether a container exited with 0. It does not remember which step failed, pass
results between steps or wait for a person. The referral pipeline needs all three, so it will use
Temporal.
