# 10×6 演示资料数据集

版本：`demo-10x6-2026-10-10`。数据和图片仅在 `DEBUG` 构建可用；Release 中 `TestProfileSeed.candidates` 为空，不会进入生产推荐。

## 使用

- 启用/重新播种：以启动参数 `--seed-demo-profiles` 运行，或在调试代码中调用 `AppStore.seedDemoProfiles()`。操作幂等，不会创建重复账户或照片。
- 清理：以启动参数 `--cleanup-demo-profiles` 运行，或调用 `AppStore.cleanupDemoProfiles()`。只删除 ID 前缀为本清单所列的十个资料及其瞬态浏览/屏蔽/来赞状态。
- 完整重置：现有 `--reset-test-data` 仍会恢复演示资料并清除本地测试屏蔽状态。
- 图片位置：`MyApp/Assets.xcassets/Demo2026_<key>_01.imageset` 至 `_06.imageset`。每个 imageset 含一个独立 PNG，`_01` 是主照片。

## 资源清单

| Demo ID | 姓名 | 国家 | 当前城市 | 出生地 / IANA 时区 | 六张有序图片（主图在前） |
|---|---|---|---|---|---|
| `...0001` | 林悦 | CN | Shanghai | Hangzhou / Asia/Shanghai | `Demo2026_lin_yue_01` … `Demo2026_lin_yue_06` |
| `...0002` | 陈海 | CN | Shenzhen | Guangzhou / Asia/Shanghai | `Demo2026_chen_hai_01` … `Demo2026_chen_hai_06` |
| `...0003` | Maya Brooks | US | New York City | San Francisco / America/Los_Angeles | `Demo2026_maya_brooks_01` … `Demo2026_maya_brooks_06` |
| `...0004` | Ethan Reed | US | Seattle | New York City / America/New_York | `Demo2026_ethan_reed_01` … `Demo2026_ethan_reed_06` |
| `...0005` | Nora Chen | CA | Vancouver | Toronto / America/Toronto | `Demo2026_nora_chen_01` … `Demo2026_nora_chen_06` |
| `...0006` | Lucas Martin | CA | Toronto | Vancouver / America/Vancouver | `Demo2026_lucas_martin_01` … `Demo2026_lucas_martin_06` |
| `...0007` | Amelia Hart | GB | London | Manchester / Europe/London | `Demo2026_amelia_hart_01` … `Demo2026_amelia_hart_06` |
| `...0008` | Dev Patel | GB | Manchester | London / Europe/London | `Demo2026_dev_patel_01` … `Demo2026_dev_patel_06` |
| `...0009` | Sophie Nguyen | AU | Melbourne | Sydney / Australia/Sydney | `Demo2026_sophie_nguyen_01` … `Demo2026_sophie_nguyen_06` |
| `...0010` | Jack Wilson | AU | Sydney | Melbourne / Australia/Melbourne | `Demo2026_jack_wilson_01` … `Demo2026_jack_wilson_06` |

每组顺序统一为：主肖像、日常街拍、全身照、兴趣活动、户外/旅行、放松抓拍。出生日期、时间、性别、偏好、身高、标签、关系意向及中文介绍的规范值位于 `MyApp/TestProfileSeed.swift`；出生信息由现有 `BaziEngine` 读取，未把柱值硬编码进公开资料。
