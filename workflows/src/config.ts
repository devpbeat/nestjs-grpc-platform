import { TASK_QUEUE } from './types';

export const config = {
  address: process.env.TEMPORAL_ADDRESS ?? 'localhost:7233',
  namespace: process.env.TEMPORAL_NAMESPACE ?? 'default',
  /** A preview gets its own queue, so it never takes work from the shared worker. */
  taskQueue: process.env.TEMPORAL_TASK_QUEUE ?? TASK_QUEUE,
};
