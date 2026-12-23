import { Client, Connection } from '@temporalio/client';
import { config } from './config';
import { EncryptionCodec } from './encryption';
import type { Report } from './types';
import { workflowIdFor } from './workflow-id';
import { importReport } from './workflows';

/** Submits one synthetic report and prints the result. Usage: submit.js [reportId] */
async function main(): Promise<void> {
  const report: Report = {
    reportId: process.argv[2] ?? `demo-${Date.now()}`,
    patient: { familyName: 'Example', givenName: 'Ada', birthDate: '1970-01-01' },
    primarySite: 'Breast',
    text: 'Synthetic pathology report',
  };
  const connection = await Connection.connect({ address: config.address });
  try {
    const client = new Client({
      connection,
      namespace: config.namespace,
      dataConverter: { payloadCodecs: [EncryptionCodec.fromEnv()] },
    });
    const result = await client.workflow.execute(importReport, {
      args: [report],
      taskQueue: config.taskQueue,
      workflowId: workflowIdFor(report.reportId),
      // A finished report cannot run again. One that failed can be sent again.
      workflowIdReusePolicy: 'ALLOW_DUPLICATE_FAILED_ONLY',
    });
    console.log(JSON.stringify(result));
  } finally {
    await connection.close();
  }
}

main().catch((error) => {
  console.error(error.message);
  process.exit(1);
});
