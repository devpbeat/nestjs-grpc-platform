import { createApp } from './server.js';
import { createVisits } from './visits.js';

const port = Number(process.env.PORT ?? 8080);
const visits = createVisits(process.env.DATABASE_URL);
let stopping = false;
const app = createApp({
  greeting: process.env.GREETING,
  apiToken: process.env.API_TOKEN,
  isReady: () => !stopping,
  visits,
});

app.listen(port, () => console.log(`hello listening on ${port}`));

// Kubernetes sends SIGTERM before it stops a Pod: finish open requests, then exit.
process.on('SIGTERM', () => {
  stopping = true;
  app.close(async () => {
    await visits.close();
    process.exit(0);
  });
});
