# 离线地区资源来源

资源文件：`google_address_2026-10-30.json`，获取日期：2026-10-30。

## Google 地址元数据

- 原作者：Google LLC。
- 查询入口：https://chromium-i18n.appspot.com/ssl-address
- 聚合数据入口：https://chromium-i18n.appspot.com/ssl-aggregate-address/data/{country_code}
- 元数据文档：https://github.com/google/libaddressinput/wiki/AddressValidationMetadata
- 数据许可：Creative Commons Attribution 4.0 International（CC BY 4.0）。
- 许可全文：https://creativecommons.org/licenses/by/4.0/legalcode
- 许可说明：https://creativecommons.org/licenses/by/4.0/

ClCrm对CN、JP、KR、HK、MO、SG、US、CA、MX的聚合地址资料提取可用子地区及本地/拉丁名称，过滤语言变体，使用来源完整路径的SHA-256前24位生成带命名空间的资源标识；对CN配置排除港澳台路径，港澳使用单独地址配置。原数据经筛选、结构化和字段裁剪，不是未经修改的原始数据库。代码使用许可与地址数据许可分开处理。

源数据不保证包含全部行政区划、邮政城市、道路、建筑或实时变更。没有子地区不意味着当地没有相应行政单位。使用者可保留自由文本，界面明确标记来源覆盖边界。运行时不向Google发送客户资料，也不联网抓取更新。

## 澳门补充分组

澳门半岛、氹仔、路环和路氹为ClCrm编排的地理浏览分组，标识使用`clcrm-mo-*`，来源键使用`ClCrm/business-geography/MO/*`，不能视为澳门官方行政区划。

事实依据：澳门旅游局《感受澳门》介绍澳门半岛、氹仔、路环及路氹填海区。本项目只采用地理名称事实，没有复制宣传内容或地图。

https://content.macaotourism.gov.mo/uploads/mgto_brochures/68fdeff1fdcf6aca24a5b36a8084a13f0e504b3f.pdf

应用“我的 → 地区资料”及Excel导出说明保留来源与署名。未来更换资源版本时，应保留旧节点关联，显式处理名称变更及拆分合并，不按翻译名称重新生成客户关联。

维护样例及现有安装更新注意事项见项目`docs/vibe/2026-10-30_12-57-32-国家地区数据维护样例说明.md`。现有地区资源只在首次创建和schema1升级到2时初始化；修改资产文件不会自动重写已安装用户的地区表，后续更新必须显式增加保留旧ID的事务迁移。
