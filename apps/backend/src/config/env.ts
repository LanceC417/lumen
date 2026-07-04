export interface BackendEnv {
  port: number;
  adminToken: string;
}

// 环境变量集中解析，后续接数据库、对象存储和密钥校验时只需要改这一处。
export function readEnv(env: NodeJS.ProcessEnv = process.env): BackendEnv {
  return {
    port: Number(env.PORT ?? 8787),
    adminToken: env.ADMIN_TOKEN ?? "local-dev-token"
  };
}
