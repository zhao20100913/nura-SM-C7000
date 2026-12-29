# 充电支持（SM5705）

更新：2026-12-30（对应底座 `nura-c7-156`、Ubuntu `ubuntu-26.04-fix7`）

## 当前实现

C7 的充电子系统是一颗 **Silicon Mitus SM5705**（MUIC + 开关充电器 + 电量计），
挂在 bit-bang I2C 上，驱动来自 `wh1ter0z3/gts3lwifi-mainline` 的主线 SM5705
实现（GPL-2.0），替换了本仓库早期手写的简化驱动。

| 功能 | I2C 地址 / 总线 | 中断 | 驱动 / DTS 节点 |
|---|---|---|---|
| MUIC（BC1.2） | 0x25，i2c-sm5705（SDA GPIO98 / SCL GPIO99） | GPIO63 | `extcon-sm5705.c`，`extcon@25` |
| 充电器 | 0x49，同一条 i2c-sm5705 总线 | GPIO61 | `sm5705-charger.c`，`charger@49` |
| 电量计 | 0x71，独立的 i2c-sm5705-fg（SDA GPIO39 / SCL GPIO38） | GPIO62 | `sm5705-fuelgauge.c`，`fuel-gauge@71` |

关键点：

- **GPIO38/39 必须不在 `gpio-reserved-ranges` 里**，否则 i2c-gpio 无法申请线，
  电量计驱动根本不会 probe。当前保留范围拆成 `<25 13>, <40 10>` 来放开它们。
- 电量计是 **16 位小端**，且它在 i2c-gpio 上；驱动用原生 `i2c_transfer`
  读两个字节，按 little-endian 组装（不能用大端，也不要依赖 SMBus emulation）。
- 充电器有 `monitored-battery`（simple-battery）和 `extcon`（MUIC）。
- 电量计有 `monitored-battery` 和 `power-supplies = <&charger>`；它的 `STATUS`
  会委托给充电器，UPower 能正确显示充放电状态。
- `CONFIG_EXTCON_SM5705=y`、`CONFIG_SM5705_CHARGER=y`、
  `CONFIG_SM5705_FUELGAUGE=y`。

## 电池参数（simple-battery）

C7 是 3300 mAh 高压 Li-ion 电芯。`dts/msm8953-samsung-c7lte.dts` 的 `battery`
节点：

- 设计容量 3300 mAh，能量 12.7 Wh
- 充电截止电压 **4.37 V**（原厂 `battery,chg_float_voltage`）
- 恒流充电电流 **2.1 A**（原厂 mains fast_charging_current）
- 截止电流 **330 mA**（原厂 full_check_current_1st）
- `alert-celsius = <0 55>`

## 充电行为

- MUIC 做 BC1.2 检测，充电器按类型设置输入限流：
  - SDP（普通 USB 口）500 mA
  - CDP 1.5 A
  - DCP（墙充）1.8 A
- **AFC / QC 2.0 9 V 默认关闭**（`sm5705_muic.afc` 参数默认 0）；需要 9 V
  快充时可试内核参数 `sm5705_muic.afc=1`。先验证 5 V 档。
- 驱动在 probe 时会接管 `CNTL`，把 bootloader 或旧驱动留下的 suspend(0)
  改成 `CHG_ON(5)`，所以系统启动后再插线也会被检测到。充电看门狗按原厂默认
  不启用。
- 按电池温度做温区限流（固定 warm 41 °C / cool 15 °C，硬保护用
  `alert-celsius`）。**目前没有接 C7 外部电池热敏电阻**，电量计 `TEMP`
  读的是 SM5705 芯片温度，可能比电池温度更早触发限流；下一步可从三星下游
  `battery,temp_table_adc` / `sec_thermistor` 把 PM8953 VADC 通道接上。
- 电量计**不加载电池模型**（主线 gts3lwifi 方案也不加载，依赖原厂固件
  留在电量计里的模型）。如果 `dmesg` 出现 `gauge lost its battery model` 或
  SOC 异常，需要再移植三星的 OCV/RCE 参数表初始化。

## 真机测试

```sh
ls /sys/class/power_supply
cat /sys/class/power_supply/sm5705-charger/uevent
cat /sys/class/power_supply/sm5705-battery/uevent
dmesg | grep -iE 'sm5705|extcon|charger|battery'

# 充电器属性（sysfs 名字以实际枚举为准）
cat /sys/class/power_supply/sm5705-charger/online
cat /sys/class/power_supply/sm5705-charger/status
cat /sys/class/power_supply/sm5705-charger/usb_type
cat /sys/class/power_supply/sm5705-charger/input_current_limit
cat /sys/class/power_supply/sm5705-charger/constant_charge_current
cat /sys/class/power_supply/sm5705-charger/constant_charge_voltage
```

预期：

- `dmesg` 有三条 probe 日志：`SM5705 MUIC, id ...`、`SM5705 charger, id ...`、
  `SM5705 fuel gauge, id ...`。
- 插墙充：`usb_type` 为 `DCP`，`input_current_limit` 约 1800000 µA，`online=1`，`status=Charging`。
- 插电脑 USB：`usb_type` 为 `SDP`，输入限流 500 mA。
- `sm5705-battery` 的 `capacity`、`voltage_now`、`current_now`、`temp` 可读；
  `status` 跟随充电器。

## 排查

- 没有 `sm5705-charger`：看 MUIC/充电器 I2C 是否报错；确认 GPIO61/63 没被保留。
- 没有 `sm5705-battery`：看电量计 dmesg 是否有 `-ENXIO`/`-EIO`；确认 GPIO38/39
  已放开且 i2c-sm5705-fg 节点存在。
- 有充电器但一直是 500 mA：检查 `usb_type` 是否识别成 SDP；原装 AFC 充电器在
  AFC 关闭时也应被 MUIC 当成 DCP。
- 电量读数不对：先看是否 `gauge lost its battery model`，再考虑接电池模型和
  外部热敏电阻。
- 旧手写驱动和早期"电量计未工作"的记录已作废；保留此前的 CHANGELOG 历史以
  查旧版本。
