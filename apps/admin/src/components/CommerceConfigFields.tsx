import type { CommerceConfig } from '@lumen/shared';

interface CommerceConfigFieldsProps {
  value: CommerceConfig;
  onChange: (value: CommerceConfig) => void;
}

/** AppGallery 商品配置只控制购买入口；服务端验签和订单绑定不能由后台表单绕过。 */
export function CommerceConfigFields(props: CommerceConfigFieldsProps) {
  return (
    <section className="panel-section">
      <div className="section-heading-row">
        <div>
          <h3>AppGallery 订阅商品</h3>
          <p>商品 ID 只控制客户端展示和购买发起；Pro 解锁仍必须通过服务端验签。</p>
        </div>
      </div>
      <div className="form-grid two-columns">
        <label>
          月度订阅商品 ID
          <input
            maxLength={160}
            onChange={(event) => props.onChange({
              ...props.value, monthlyProductId: event.target.value.trim()
            })}
            placeholder="未配置时隐藏购买入口"
            value={props.value.monthlyProductId}
          />
        </label>
        <label>
          年度订阅商品 ID
          <input
            maxLength={160}
            onChange={(event) => props.onChange({
              ...props.value, yearlyProductId: event.target.value.trim()
            })}
            placeholder="未配置时隐藏购买入口"
            value={props.value.yearlyProductId}
          />
        </label>
      </div>
      <div className="notice warning" role="status">
        发布商品 ID 不会绕过服务端 AppGallery 验签；商业凭据未部署时仍会失败关闭。
      </div>
    </section>
  );
}
