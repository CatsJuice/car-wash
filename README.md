# car-wash · 精洗模拟

在线演示：<https://car-wash.oooo.so/>（首次加载约 12 MB）

洗车房里的 3D 精洗模拟：一台车 + 洞洞板药剂墙。流体（水、泡沫、除锈剂锈水）会沿车身真实流动、从下沿滴落并在地面积成一摊。可以在「车库」里上传自己的车。

> ⚠️ **仅限学习与交流，禁止商用。** 详见 [LICENSE](LICENSE)。默认车辆 “Car Concept” 由 Eric Chadwick / Darmstadt Graphics Group 制作，CC BY 4.0，见 [public/cars/NOTICE.md](apps/web/public/cars/NOTICE.md)。

```bash
cd apps/web
npm install
npm run dev
```

## 玩法

| 步骤 | 做法 |
| --- | --- |
| 轮毂除锈 | 除锈剂一下一下点喷轮毂 → 等十几秒渗出深红色锈水 → 水枪冲净 |
| 轮胎清洁 | 轮胎清洁剂（泡沫）→ 轮胎刷来回刷到泡沫变黄 → 冲净 |
| 预洗 | 水枪 + PA 壶 + 预洗液全车覆盖 → 清水冲掉泥沙 |
| 正洗 | PA 壶 + 正洗液打泡 → 洗车手套带走泡沫和污垢 → 冲净 |
| 收水 | 大风枪把水珠赶到边缘吹掉 + 大毛巾擦干 |
| 轮胎上光 | 上蜡刷 + 轮胎上光剂涂胎壁 |

没预洗就上手套擦、或带泥用毛巾，会累积「划痕风险」。

## 车库

左上角流程面板里的「车库」：

- **上传**：`.glb` 或单文件 `.gltf`（支持 Draco / Meshopt 压缩）。模型只存在你本机浏览器的 IndexedDB 里，不会上传到任何地方。
- **自动适配**：长轴转到前后方向、按名称判断车头、尺寸不合理时缩放到 3.6–5.2 m、落地居中；按材质和节点名把零件分成车身 / 玻璃 / 轮毂 / 轮胎 / 内饰，从轮毂轮胎几何里找出四个轮子，快速视角跟着车自动调整。
- 车头方向反了点「掉头」；还可以改名、删除。
- 带底座、展台或背景的模型（比如整个场景）会把这些也当成车身一起洗，最好先在建模软件里删掉。
- 真实车型即使模型免费，外观和标识通常也受保护，请确认你有权使用。

### 本地车辆包（不入库）

`apps/web/public/car/` 已被 git 忽略。把 `apps/web/tools/convert-laya.mjs` 转出来的 `car.glb` + `materials.json` + `img/` 放进去，车库里会多出一台只在本机可见的车，用原材质名重建的专用材质。这个目录里的内容永远不要提交或部署。

## 操作

| 操作 | 按键 |
| --- | --- |
| 使用工具 | 左键（喷壶一下一下点；水枪、风枪按住） |
| 环视 | 空白处左键拖动 |
| 平移 | 右键拖动 / WASD |
| 远近 | 滚轮 |
| 快速视角 | 右上角面板，或 Z 全车 · X/C/V/B 四个轮子 · N 机盖 · M 车顶 · `,` `.` 左右侧 · `;` `/` 车头车尾 |
| 切换药剂 / 工具 | 数字键，或点药剂墙上的物品 |

## 结构

- `apps/web/src/car.js` 载入任意 glTF 车模：摆正缩放、零件分类、找轮子、合并碰撞体（BVH）
- `apps/web/src/garage.js` 车库：内置车辆、本地上传（IndexedDB）、掉头 / 改名 / 删除、缩略图
- `apps/web/src/wash.js` 包裹车身的体素状态（脏污 / 泡沫 / 水 / 药剂 / 锈水）、沿表面向下的流动模拟和各工具的作用规则
- `apps/web/src/washShader.js` 把脏污、泡沫、水珠、除锈反应注入 `MeshPhysicalMaterial`
- `apps/web/src/beads.js` 被风枪吹动、贴着漆面滑行的水珠
- `apps/web/src/floor.js` 地面积液（锈水 / 泡沫 / 水）
- `apps/web/src/particles.js` 喷雾、水柱、滴落用的实例化粒子
- `apps/web/src/room.js` 洗车房、灯光、药剂墙；`apps/web/src/props.js` 场景陈设；`src/models.js` 药剂瓶和工具模型
- `apps/web/src/audio.js` 程序化音效
- `apps/web/src/main.js` 相机与快速视角、输入、工具、流程与 UI
- `apps/web/tools/convert-laya.mjs` 把 LayaAir 3 资源包（`.lh/.lm/.lmat`）转成 glTF

## 许可

本项目**不是开源软件**，采用仅限学习与交流的非商业许可，完整条款见 [LICENSE](LICENSE)：

- **原创代码与内容**：仅可用于个人学习研究、非营利教学和非商业技术交流；禁止商用；除作者的官方演示外禁止公开部署运营；非商业再分发须保留本协议。
- **第三方资源**：`apps/web/public/cars/carconcept.glb` 适用 CC BY 4.0（署名 Eric Chadwick / Darmstadt Graphics Group），`apps/web/public/draco/` 适用 Apache 2.0。
- **用户自备车辆**（车库上传、本地 `apps/web/public/car/`）：不属于本仓库，使用者自行负责其版权，不得提交或公开部署。
- 场景中的「净界 DETAIL LAB」等品牌和产品均为虚构。
