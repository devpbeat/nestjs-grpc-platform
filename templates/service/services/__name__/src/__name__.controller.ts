import { status } from '@grpc/grpc-js';
import { Controller, UseInterceptors } from '@nestjs/common';
import { RpcException } from '@nestjs/microservices';
import {
  __Name__ServiceControllerMethods,
  type PingRequest,
  type PingResponse,
  type __Name__ServiceController,
} from './generated/referrals/__name__/v1/__name__.js';
import { MetricsInterceptor } from './metrics.js';

@Controller()
@UseInterceptors(MetricsInterceptor)
@__Name__ServiceControllerMethods()
export class __Name__Controller implements __Name__ServiceController {
  ping({ message }: PingRequest): PingResponse {
    if (!message.trim()) {
      throw new RpcException({ code: status.INVALID_ARGUMENT, message: 'message is required' });
    }
    return { message };
  }
}
