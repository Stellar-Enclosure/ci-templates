# 租户入口 Phase 4B-1 后端制品封存计划补充

用户选择 A，授权将批准源码快进到内网 GitLab 并构建、封存 Nexus 和 Harbor 制品。步骤以
platform-deploy 的 Phase 3 发布前置条件 §1 和 Phase 4A 已批准源码为基线。本次封存禁止环境部署、数据写入、迁移和流量切换。

先在 Nexus 对现有 POM、JAR 与版本空位回读。按守柄 Starter → 天枢 Starter → RPC Adapter、剑身 Starter、玉衡 WebMVC Starter
→ 五个 Admin 的依赖顺序封存。两个空 Maven cache 从内网 Nexus 解析，核对 POM/JAR SHA-256。
Outbox 固定为 0.0.2-20261127.005907-1，保留原 release 和本地主缓存。每个 Admin 用已推全 SHA 和唯一 buildId
执行 permission-producer verify，核对 FULL、module input、JAR 摘要和镜像内同一 JAR。
Harbor 使用固定的 Stage 11 基础镜像、非 root 入口、镜像 digest 和源码及制品 OCI labels。

先检查保护分支与 CI 作业范围，再内网快进推送。原生 runner 缺容量时，保留失败证据并使用受控本机构建同一已推源码，
经 pve-admin 的认证 TLS 制品通道封存，记录真实 builder 与工具链。停止条件包括旧 GAV 冲突、锁定解析差异、manifest 不完整，
以及镜像内容与已验 JAR 不符。回退时保留已发布坐标和 digest，使用现有旧制品或另发新版本。

## 仓库范围

限定 ci/maven.sh、ci/build-push-image.sh 和 README。仅受保护的 Java 显式 opt-in 使用干净 Nexus cache、verify 与归档，并从已验证的归档生成 OCI labels。验证正常分支、缺 receipt 和错摘要的拒绝分支。
