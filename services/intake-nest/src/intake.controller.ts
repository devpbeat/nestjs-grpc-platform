import { status, type Metadata, type ServerUnaryCall } from '@grpc/grpc-js';
import { Controller, Inject, Logger, UseInterceptors } from '@nestjs/common';
import { RpcException } from '@nestjs/microservices';
import { WorkflowExecutionAlreadyStartedError, type Client } from '@temporalio/client';
import {
  IntakeServiceControllerMethods,
  type IntakeServiceController,
  type SubmitReportRequest,
  type SubmitReportResponse,
} from './generated/referrals/intake/v1/intake.js';
import { TracingInterceptor } from './grpc-tracing.js';
import { MetricsInterceptor } from './metrics.js';
import { RouterClient } from './router.client.js';
import { InvalidReport, validate, type ValidReport } from './validate.js';

export const TEMPORAL_CLIENT = Symbol('TEMPORAL_CLIENT');
export type TemporalClient = Pick<Client, 'workflow' | 'withDeadline'>;

// These names are shared with the worker, see workflows/src.
const DEFAULT_TASK_QUEUE = 'referrals';
const WORKFLOW_TYPE = 'importReport';

/** Without a limit, callers would wait over 20 seconds for an answer while Temporal is down. */
const START_TIMEOUT_MS = 5_000;

@Controller()
@UseInterceptors(MetricsInterceptor, TracingInterceptor)
@IntakeServiceControllerMethods()
export class IntakeController implements IntakeServiceController {
  private readonly logger = new Logger(IntakeController.name);

  constructor(
    @Inject(TEMPORAL_CLIENT) private readonly temporal: TemporalClient,
    @Inject(RouterClient) private readonly router: RouterClient,
  ) {}

  async submitReport(
    request: SubmitReportRequest,
    _metadata?: Metadata,
    call?: ServerUnaryCall<SubmitReportRequest, SubmitReportResponse>,
  ): Promise<SubmitReportResponse> {
    const report = this.check(request);
    const callerDeadline = Number(call?.getDeadline() ?? Infinity);
    const navigatorTeam = await this.router.teamFor(report.primarySite, callerDeadline);
    const taskQueue = process.env.TEMPORAL_TASK_QUEUE ?? DEFAULT_TASK_QUEUE;
    // IDs are unique per Temporal namespace. Without its own prefix, a preview would treat a report
    // that the shared services already imported as a repeat.
    const prefix = taskQueue === DEFAULT_TASK_QUEUE ? 'referral' : taskQueue;
    const workflowId = `${prefix}-${report.reportId}`;
    try {
      await this.temporal.withDeadline(Date.now() + START_TIMEOUT_MS, () =>
        this.temporal.workflow.start(WORKFLOW_TYPE, {
          args: [{ ...report, navigatorTeam }],
          taskQueue,
          workflowId,
          // A finished report cannot run again. One that failed can be sent again.
          workflowIdReusePolicy: 'ALLOW_DUPLICATE_FAILED_ONLY',
        }),
      );
      return { workflowId, alreadySubmitted: false, navigatorTeam };
    } catch (error) {
      // The sender retried: answer as if this were the first time.
      if (error instanceof WorkflowExecutionAlreadyStartedError) {
        return { workflowId, alreadySubmitted: true, navigatorTeam };
      }
      this.logger.error(`could not start ${workflowId}: ${(error as Error).message}`);
      throw new RpcException({
        code: status.UNAVAILABLE,
        message: 'The import could not be started. Try again.',
      });
    }
  }

  private check(request: SubmitReportRequest): ValidReport {
    try {
      return validate(request);
    } catch (error) {
      if (!(error instanceof InvalidReport)) throw error;
      throw new RpcException({ code: status.INVALID_ARGUMENT, message: error.message });
    }
  }
}
