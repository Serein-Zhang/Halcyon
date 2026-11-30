## 变更说明

<!-- 说明问题、实现方式，以及用户可见的变化。 -->

## 验证

- [ ] `sh Scripts/check/check-localization.sh`
- [ ] `sh Scripts/check/run-csmc-tests.sh`
- [ ] `swift test --configuration debug`
- [ ] `sh Scripts/build/build-app.sh release`
- [ ] 已记录未运行的检查及原因（如有）

## 硬件与发布边界

- [ ] 本变更默认不写 SMC、不改变风扇状态、不调用 `sudo`、不注册服务，也不连接第三方特权 helper
- [ ] 如涉及真实硬件写入、签名、发布或管理员授权，已明确标注，并将其留给单独授权与现场验收
- [ ] 未知或不可读的传感器值不会被当作零

## 风险与回退

<!-- 写明受影响的机型/系统、已知风险和回退方式；无则填“无”。 -->
