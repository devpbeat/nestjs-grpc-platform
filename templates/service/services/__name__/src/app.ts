import 'reflect-metadata';
import path from 'node:path';
import { Module, type INestMicroservice } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { Transport, type GrpcOptions } from '@nestjs/microservices';
import { HealthImplementation } from 'grpc-health-check';
import { REFERRALS___NAME___V1_PACKAGE_NAME } from './generated/referrals/__name__/v1/__name__.js';
import { __Name__Controller } from './__name__.controller.js';

// The image copies the contracts to ./proto. In the repository they are at the top level.
export const PROTO_ROOT = path.resolve(process.env.PROTO_ROOT ?? '../../proto');
export const PROTO_FILE = path.join(PROTO_ROOT, 'referrals/__name__/v1/__name__.proto');

@Module({ controllers: [__Name__Controller] })
class __Name__Module {}

export function create__Name__App(url: string): Promise<INestMicroservice> {
  return NestFactory.createMicroservice<GrpcOptions>(__Name__Module, {
    logger: ['error', 'warn'],
    transport: Transport.GRPC,
    options: {
      url,
      package: REFERRALS___NAME___V1_PACKAGE_NAME,
      protoPath: PROTO_FILE,
      // With defaults, a field that was not sent arrives as an empty value instead of undefined.
      loader: { includeDirs: [PROTO_ROOT], defaults: true },
      // Standard gRPC health service, used by the Kubernetes probes.
      onLoadPackageDefinition: (_pkg, server) =>
        new HealthImplementation({ '': 'SERVING' }).addToServer(server),
    },
  });
}
