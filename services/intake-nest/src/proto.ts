import path from 'node:path';

// The image copies the contracts to ./proto. In the repository they are at the top level.
export const PROTO_ROOT = path.resolve(process.env.PROTO_ROOT ?? '../../proto');
