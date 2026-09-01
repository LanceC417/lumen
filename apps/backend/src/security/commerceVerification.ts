export interface HuaweiIdentityEvidence {
  authorizationCode: string;
  idToken: string;
  openId: string;
  nonce: string;
}

export interface VerifiedHuaweiIdentity {
  /** 由服务端验证后的华为账号 subject 派生，不能直接信任客户端 OpenID。 */
  userId: string;
}

export interface VerifiedHarmonyPurchase {
  productId: string;
  orderId: string;
  expiresAt: string;
}

/**
 * 商业服务适配口由部署层实现：账号授权码交换、ID Token/JWKS 校验、IAP JWS
 * 签名与订阅状态查询必须全部在服务端完成，路由层从不解析客户端自报字段来发权益。
 */
export interface CommerceVerificationProvider {
  verifyHuaweiIdentity(evidence: HuaweiIdentityEvidence): Promise<VerifiedHuaweiIdentity>;
  verifyHarmonyPurchase(purchaseData: string, expectedUserId: string): Promise<VerifiedHarmonyPurchase>;
}

export class CommerceProviderUnavailableError extends Error {
  constructor(message = 'AppGallery 商业服务尚未配置') {
    super(message);
  }
}

/** 仅供适配器的固定凭据校验文案使用；未知系统异常不得作为 401 原文发送给客户端。 */
export class CommerceEvidenceError extends Error {}

/** 本地开发默认失败关闭，避免未配置商业凭据时意外签发 Pro。 */
export class UnconfiguredCommerceVerificationProvider implements CommerceVerificationProvider {
  async verifyHuaweiIdentity(_evidence: HuaweiIdentityEvidence): Promise<VerifiedHuaweiIdentity> {
    throw new CommerceProviderUnavailableError();
  }

  async verifyHarmonyPurchase(_purchaseData: string,
    _expectedUserId: string): Promise<VerifiedHarmonyPurchase> {
    throw new CommerceProviderUnavailableError();
  }
}
