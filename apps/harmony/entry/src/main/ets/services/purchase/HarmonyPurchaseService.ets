import { common } from '@kit.AbilityKit';
import { iap } from '@kit.IAPKit';

export interface LumenSubscriptionProductIds {
  monthly: string;
  yearly: string;
}

export interface LumenSubscriptionProduct {
  productId: string;
  name: string;
  description: string;
  localPrice: string;
  currency: string;
  microPrice: number;
}

export interface LumenPurchaseEvidence {
  purchaseData: string;
  source: 'purchase' | 'restore';
}

/**
 * HarmonyOS IAP 订阅边界。purchaseData 是 AppGallery 签名的 JWS，只能上传后端验证；
 * 客户端解析或看到“购买成功”都不能直接解锁 Pro。
 */
export class HarmonyPurchaseService {
  static async queryProducts(context: common.UIAbilityContext,
    ids: LumenSubscriptionProductIds): Promise<LumenSubscriptionProduct[]> {
    HarmonyPurchaseService.validateIds(ids);
    try {
      await iap.queryEnvironmentStatus(context);
      const parameter: iap.QueryProductsParameter = {
        productType: iap.ProductType.AUTORENEWABLE,
        productIds: [ids.monthly, ids.yearly]
      };
      const products = await iap.queryProducts(context, parameter);
      const result: LumenSubscriptionProduct[] = [];
      for (let index = 0; index < products.length; index += 1) {
        const item = products[index];
        result.push({
          productId: item.id,
          name: item.name,
          description: item.description,
          localPrice: item.localPrice === undefined
            ? `${(item.microPrice / 1_000_000).toFixed(2)} ${item.currency}` : item.localPrice,
          currency: item.currency,
          microPrice: item.microPrice
        });
      }
      return result;
    } catch {
      throw new Error('暂时无法读取 AppGallery 订阅商品，请稍后重试');
    }
  }

  static async purchase(context: common.UIAbilityContext, productId: string,
    accountBinding: string): Promise<LumenPurchaseEvidence> {
    HarmonyPurchaseService.validateIdentifier(productId, '订阅商品 ID');
    HarmonyPurchaseService.validateIdentifier(accountBinding, '账号绑定标识');
    try {
      await iap.queryEnvironmentStatus(context);
      const parameter: iap.PurchaseParameter = {
        productId,
        productType: iap.ProductType.AUTORENEWABLE,
        applicationUserName: accountBinding
      };
      const result = await iap.createPurchase(context, parameter);
      if (result.purchaseData.trim() === '') {
        throw new Error('AppGallery 没有返回可验证的订阅凭据');
      }
      return { purchaseData: result.purchaseData, source: 'purchase' };
    } catch {
      throw new Error('订阅购买未完成，未产生任何 Pro 权益');
    }
  }

  static async restore(context: common.UIAbilityContext): Promise<LumenPurchaseEvidence[]> {
    try {
      await iap.queryEnvironmentStatus(context);
      const parameter: iap.QueryPurchasesParameter = {
        productType: iap.ProductType.AUTORENEWABLE,
        queryType: iap.PurchaseQueryType.ALL
      };
      const result = await iap.queryPurchases(context, parameter);
      const evidence: LumenPurchaseEvidence[] = [];
      for (let index = 0; index < result.purchaseDataList.length; index += 1) {
        const purchaseData = result.purchaseDataList[index].trim();
        if (purchaseData !== '') {
          evidence.push({ purchaseData, source: 'restore' });
        }
      }
      return evidence;
    } catch {
      throw new Error('暂时无法恢复 AppGallery 订阅，请稍后重试');
    }
  }

  private static validateIds(ids: LumenSubscriptionProductIds): void {
    HarmonyPurchaseService.validateIdentifier(ids.monthly, '月度订阅商品 ID');
    HarmonyPurchaseService.validateIdentifier(ids.yearly, '年度订阅商品 ID');
    if (ids.monthly === ids.yearly) {
      throw new Error('月度与年度订阅不能使用相同商品 ID');
    }
  }

  private static validateIdentifier(value: string, label: string): void {
    if (value.trim().length < 3 || value.trim().length > 160 || /[\u0000-\u001f\u007f]/.test(value)) {
      throw new Error(`${label}尚未正确配置`);
    }
  }
}
