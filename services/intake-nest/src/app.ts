import 'reflect-metadata';
import path from 'node:path';
import type { DynamicModule, INestMicroservice } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { Transport, type GrpcOptions } from '@nestjs/microservices';
import { HealthImplementation } from 'grpc-health-check';
import { REFERRALS_INTAKE_V1_PACKAGE_NAME } from './generated/referrals/intake/v1/intake.js';
import { IntakeController, TEMPORAL_CLIENT, type TemporalClient } from './intake.controller.js';

// The image copies the contracts to ./proto. In the repository they are at the top level.
export const PROTO_ROOT = path.resolve(process.env.PROTO_ROOT ?? '../../proto');
export const PROTO_FILE = path.join(PROTO_ROOT, 'referrals/intake/v1/intake.proto');

class IntakeModule {
  static with(temporal: TemporalClient): DynamicModule {
    return {
      module: IntakeModule,
      controllers: [IntakeController],
      providers: [{ provide: TEMPORAL_CLIENT, useValue: temporal }],
    };
  }
}

export interface IntakeOptions {
  url: string;
  temporal: TemporalClient;
}

export function createIntakeApp({ url, temporal }: IntakeOptions): Promise<INestMicroservice> {
  return NestFactory.createMicroservice<GrpcOptions>(IntakeModule.with(temporal), {
    logger: ['error', 'warn'],
    transport: Transport.GRPC,
    options: {
      url,
      package: REFERRALS_INTAKE_V1_PACKAGE_NAME,
      protoPath: PROTO_FILE,
      // With defaults, a field that was not sent arrives as an empty value instead of undefined.
      loader: { includeDirs: [PROTO_ROOT], defaults: true },
      // Standard gRPC health service, used by the Kubernetes probes.
      onLoadPackageDefinition: (_pkg, server) =>
        new HealthImplementation({ '': 'SERVING' }).addToServer(server),
    },
  });
}
