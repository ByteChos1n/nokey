# 第三方资源

本项目的代码和文档以 [MIT 许可](LICENSE) 发布。下面这些资源不属于 MIT 的授权范围，各自沿用原有条款。

**不可商用或有附加义务的标识（单列）**

| 文件 | 来源 | 条款 | 说明 |
| --- | --- | --- | --- |
| `Web/brands/llama-cpp.svg` | ggml-org/llama-brand | CC BY-NC 4.0 | 仅按其品牌使用许可用于识别 llama.cpp，不可商用 |
| `Web/brands/sglang.png` | SGLang Team | CC BY-NC-ND 4.0 | 仅等比缩小，不可商用，不可演绎 |
| `Web/brands/koboldcpp.png` | LostRuins/koboldcpp | AGPL-3.0 | 来自 AGPL 仓库，许可全文随构建嵌入 |

这些标识不随本项目代码授予任何商用许可。要商业分发构建产物，请先替换或移除它们；把目录里对应条目改成 Lucide 图标即可通过构建检查。

- 服务目录 164 项均有图标，来源逐项记录在 `tools/brand_icons.json`：
  - 121 项来自 [Lobe Icons](https://github.com/lobehub/lobe-icons/tree/master/packages/static-svg) 的 `@lobehub/icons-static-svg@1.107.0`（MIT）和 [Simple Icons](https://github.com/simple-icons/simple-icons) 的 `simple-icons@15.22.0`（CC0 1.0，使用其公布的品牌色），放在 `Web/brands/`，用 `python3 tools/import_icons.py <node_modules>` 离线重新导入并检查格式，再次运行不产生差异。
  - 42 项按来源锁定：取自各服务网站图标、项目仓库（GitHub 来源固定到 commit）、[models.dev](https://github.com/anomalyco/models.dev)（MIT）和 [svgl](https://github.com/pheralb/svgl)（MIT）；TabbyAPI 使用维护方 The Royal Lab 的 GitHub 组织头像（tabbyapi.com 与项目无关，未使用）。文件放在 `Web/brands/`，本身就是随仓的源，清单记录来源 URL、所有者、条款和 sha256，导入和构建都按哈希核对。只做了必要的规范化（去掉 `<style>`、`<use>` 和外层尺寸，位图转为不超过 64 px 的 8 位 RGBA PNG 并去除元数据），未改形状和颜色。CoralBricks 与其订阅、两个 SingularityAPI、OMP 本地推理与网页搜索各共用一张图，只打包一次。
  - SGLang 标识（`Web/brands/sglang.png`）作者为 SGLang Team，取自 [固定 commit 的原图](https://github.com/sgl-project/sglang/blob/07dc270445bbab3e4ebe514476ad28f4eee50cfb/assets/logo_square.png)，维护方在 [issue #10698](https://github.com/sgl-project/sglang/issues/10698) 说明标识单独采用 [CC BY-NC-ND 4.0](https://creativecommons.org/licenses/by-nc-nd/4.0/)，与其代码许可分开；本项目仅将 797 px 原图（含完整外边距和阴影）等比例缩小到 64 px 显示，未做其他改动。
  - SSH 使用 `Web/icons` 里 Lucide 的 `server` 图标。
  这些标识只用于识别对应服务，不表示服务商背书，也不随本项目代码许可授权，商标归各自所有者。逐个文件的来源与 MIT、Apache 2.0、AGPL 3.0、CC BY-NC 4.0（llama.cpp 品牌使用许可）等声明见 [Web/brands/LICENSE](Web/brands/LICENSE)。目录服务缺少清单条目或文件时构建会失败；自定义服务仍使用插头，首字母仅兜底未来未知服务。
- `Web/icons/*.svg` 选自 [Lucide](https://lucide.dev/license) 的 `lucide-static@0.468.0`。保留 [ISC 许可及署名](Web/icons/LICENSE)。
- 构建会将项目的 MIT 许可、图标和上述许可文本（含 `Web/brands/LICENSE-Apache-2.0` 与 `LICENSE-AGPL-3.0`）嵌入离线页面，应用包内另带一份 `LICENSE`。不从第三方 CDN 运行脚本、下载字体或请求图标。
- `Web/mark.svg`、`Web/mark-16.svg`、`Web/appicon.svg` 和 `Web/wordmark.svg` 是本项目的标识：小写 n 与钥匙孔负空间，两颗渐隐方点代表替代真实密钥的引用；字标为手绘路径，不含第三方字体。nokey（无密钥）此前的工作名为 KeyCarta。
