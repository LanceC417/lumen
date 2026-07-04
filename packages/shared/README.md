# Lumen Shared

共享包保存 app、backend、admin 都需要遵守的类型和接口契约。

原则：

- 不依赖具体 UI 或服务端框架。
- 不放业务实现。
- 类型变更要考虑客户端和后台的兼容。
- 涉及反馈、订阅、RAW、AI Agent 的契约必须写清楚字段含义。
