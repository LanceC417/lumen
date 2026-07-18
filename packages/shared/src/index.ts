// 共享包是 app、backend、admin 之间的稳定契约。
// 这里不绑定具体框架，保证鸿蒙端、Node 服务和 Web 后台都能复用。
export * from "./contracts/analytics";
export * from "./contracts/feedback";
export * from "./contracts/config";
export * from "./contracts/health";
export * from "./contracts/subscription";
export * from "./contracts/commerce";
