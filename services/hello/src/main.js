import { createApp } from './server.js';

const port = Number(process.env.PORT ?? 8080);
let stopping = false;
const app = createApp({
  greeting: process.env.GREETING,
  apiToken: process.env.API_TOKEN,
  isReady: () => !stopping,
});

app.listen(port, () => console.log(`hello listening on ${port}`));

// Kubernetes sends SIGTERM before it stops a Pod: finish open requests, then exit.
process.on('SIGTERM', () => {
  stopping = true;
  app.close(() => process.exit(0));
});
