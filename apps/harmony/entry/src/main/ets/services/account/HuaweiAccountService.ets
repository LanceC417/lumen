import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { authentication } from '@kit.AccountKit';

export interface HuaweiAccountLoginResult {
  authorizationCode: string;
  idToken: string;
  openId: string;
  unionId: string;
  state: string;
  nonce: string;
}

/**
 * 华为账号原生登录边界。
 *
 * 客户端只把一次性 authorizationCode 和 ID Token 交给 Lumen 后端；OpenID 仅用于
 * 诊断关联，不能直接作为已认证 userId。后端完成令牌校验后才签发设备绑定会话。
 */
export class HuaweiAccountService {
  static async login(context: common.Context): Promise<HuaweiAccountLoginResult> {
    const state = `lumen-${util.generateRandomUUID()}`;
    const nonce = `login-${util.generateRandomUUID()}`;
    const provider = new authentication.HuaweiIDProvider();
    const request = provider.createLoginWithHuaweiIDRequest();
    request.forceLogin = true;
    request.state = state;
    request.nonce = nonce;
    request.idTokenSignAlgorithm = authentication.IdTokenSignAlgorithm.PS256;

    const controller = new authentication.AuthenticationController(context);
    let response: authentication.LoginWithHuaweiIDResponse;
    try {
      response = await controller.executeRequest(request) as authentication.LoginWithHuaweiIDResponse;
    } catch {
      throw new Error('华为账号登录未完成，请确认授权后重试');
    }
    if (response.state !== state || response.data === undefined) {
      throw new Error('华为账号登录状态校验失败，请重新登录');
    }
    const credential = response.data;
    if (credential.authorizationCode === undefined || credential.authorizationCode.trim() === '' ||
      credential.idToken === undefined || credential.idToken.trim() === '' ||
      credential.openID.trim() === '') {
      throw new Error('华为账号没有返回服务端可验证的登录凭据');
    }
    return {
      authorizationCode: credential.authorizationCode,
      idToken: credential.idToken,
      openId: credential.openID,
      unionId: credential.unionID,
      state,
      nonce
    };
  }
}
