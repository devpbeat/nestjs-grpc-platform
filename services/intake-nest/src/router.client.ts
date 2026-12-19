import path from 'node:path';
import type { Metadata } from '@grpc/grpc-js';
import { Logger } from '@nestjs/common';
import { ClientProxyFactory, Transport, type ClientGrpcProxy } from '@nestjs/microservices';
import { firstValueFrom, type Observable } from 'rxjs';
import {
  REFERRALS_ROUTER_V1_PACKAGE_NAME,
  ROUTER_SERVICE_NAME,
  type RouteReferralRequest,
  type RouteReferralResponse,
} from './generated/referrals/router/v1/router.js';
import { traceCall } from './grpc-tracing.js';
import { PROTO_ROOT } from './proto.js';

export const ROUTER_PROTO_FILE = path.join(PROTO_ROOT, 'referrals/router/v1/router.proto');

const ROUTE_METHOD = `${REFERRALS_ROUTER_V1_PACKAGE_NAME}.${ROUTER_SERVICE_NAME}/RouteReferral`;
const DEFAULT_TEAM = 'general';
/** Routing is optional, so it may only use a small part of the caller's time. */
const ROUTE_TIMEOUT_MS = 1_000;

/** NestJS passes these extra arguments on to gRPC, but the generated type leaves them out. */
interface RouterCalls {
  routeReferral(
    request: RouteReferralRequest,
    metadata: Metadata,
    options: { deadline: number },
  ): Observable<RouteReferralResponse>;
}

export class RouterClient {
  private readonly logger = new Logger(RouterClient.name);
  private readonly proxy: ClientGrpcProxy;
  private readonly calls: RouterCalls;

  constructor(url: string) {
    this.proxy = ClientProxyFactory.create({
      transport: Transport.GRPC,
      options: {
        url,
        package: REFERRALS_ROUTER_V1_PACKAGE_NAME,
        protoPath: ROUTER_PROTO_FILE,
        loader: { includeDirs: [PROTO_ROOT], defaults: true },
        channelOptions: {
          // Spread calls over every address behind the name, not only the first one.
          'grpc.service_config': JSON.stringify({ loadBalancingConfig: [{ round_robin: {} }] }),
          // Find new router Pods within seconds. The default is to look them up every 30 seconds.
          'grpc.dns_min_time_between_resolutions_ms': 2_000,
          'grpc.max_reconnect_backoff_ms': 2_000,
        },
      },
    }) as ClientGrpcProxy;
    this.calls = this.proxy.getService<RouterCalls>(ROUTER_SERVICE_NAME);
  }

  /** Returns the team for a body site. Never fails: a referral must not be lost over routing. */
  async teamFor(primarySite: string, callerDeadline: number): Promise<string> {
    const deadline = Math.min(callerDeadline, Date.now() + ROUTE_TIMEOUT_MS);
    try {
      const reply = await traceCall(ROUTE_METHOD, (metadata) =>
        firstValueFrom(this.calls.routeReferral({ primarySite }, metadata, { deadline })),
      );
      return reply.navigatorTeam || DEFAULT_TEAM;
    } catch (error) {
      this.logger.warn(`routing failed, using the ${DEFAULT_TEAM} team: ${(error as Error).message}`);
      return DEFAULT_TEAM;
    }
  }

  onModuleDestroy(): void {
    this.proxy.close();
  }
}
