# EVPN Multihoming Lab (Type-1 / Type-4)

使用 Containerlab、FRR 8.5.4 和 Linux bonding 搭建七节点 VXLAN 二层实验。Leaf1/2 双归接入 Host1，Leaf3 是独立远端 VTEP。通过 [验证脚本](verify-mh.ps1) 观察 **Aliasing 与 Mass Withdrawal**。本实验不使用 MLAG Peer Link，也没有共享的 Anycast VTEP 地址。

## 七节点实验拓扑（含 Leaf3 和 Host3）

[![七节点 EVPN 双活拓扑：Leaf1/2 双归 Host1，Leaf3 接入 Host3](https://raw.githubusercontent.com/century3/vxlan-evpn-mh-lab/main/topology.svg?v=7nodes)](topology.svg)

[打开 SVG 原图](topology.svg) · 图中最右侧是 Leaf3（3.3.3.3）和 Host3（192.168.1.3），用于验证 Aliasing 与 Mass Withdrawal。

- **host1**：`bond0` 802.3ad（LACP），同时接 leaf1/leaf2。两台 Leaf 的 Linux bond 都以 `44:38:39:ff:00:01` 为 `ad_actor_system`；仅配置 FRR 的 ESI 不会统一 LACP 系统 MAC。
- **leaf1/leaf2 `bond0`（slave=eth2）**：同一 ESI（`es-id 1` + `es-sys-mac 44:38:39:ff:00:01`）。FRR 的 ESI 只能配在 bond 上，不能配在普通以太网口。
- **host2**：只接 leaf2 `eth3`（单归，对照）
- **host3**：只接 Leaf3 `eth2`，从远端访问 Host1 及同一 ES 后的第二个测试 MAC。
- Overlay：VLAN 10 ↔ VNI 10，`192.168.1.0/24`

## 1. 部署（Windows PowerShell + Docker Desktop）

需要 Git、Docker Linux 容器，以及支持 802.1Q、802.3ad bonding、VXLAN 和 VLAN-aware bridge 的内核。Containerlab 使用特权容器和 Docker socket，仅在可信实验环境运行。主机镜像为 Alpine 3.20，缺少完整的 `ip` 工具时脚本会通过 `apk` 安装 `iproute2`。

[拓扑文件](vxlan-evpn-mh.clab.yml) 负责创建节点和物理链路。下列 `docker cp` 和 `docker exec` 步骤负责配置业务接口与协议，不能省略。管理口 `eth0` 由 Docker 分配，图中的管理地址仅为一次部署的示例。

```powershell
git clone https://github.com/century3/vxlan-evpn-mh-lab.git
Set-Location .\vxlan-evpn-mh-lab
docker run --rm --privileged --pid=host --network host `
  -v /var/run/docker.sock:/var/run/docker.sock `
  -v /etc/hosts:/etc/hosts `
  -v "${PWD}:/lab" -w /lab `
  ghcr.io/srl-labs/clab:latest /usr/bin/containerlab deploy -t vxlan-evpn-mh.clab.yml

docker cp .\scripts\leaf1.sh clab-vxlan-evpn-mh-leaf1:/tmp/leaf1.sh
docker cp .\scripts\leaf2.sh clab-vxlan-evpn-mh-leaf2:/tmp/leaf2.sh
docker cp .\scripts\leaf3.sh clab-vxlan-evpn-mh-leaf3:/tmp/leaf3.sh
docker cp .\scripts\spine.sh clab-vxlan-evpn-mh-spine:/tmp/spine.sh
docker cp .\scripts\host1.sh clab-vxlan-evpn-mh-host1:/tmp/host1.sh
docker cp .\scripts\host2.sh clab-vxlan-evpn-mh-host2:/tmp/host2.sh
docker cp .\scripts\host2.sh clab-vxlan-evpn-mh-host3:/tmp/host3.sh
docker exec clab-vxlan-evpn-mh-leaf1 sh /tmp/leaf1.sh
docker exec clab-vxlan-evpn-mh-leaf2 sh /tmp/leaf2.sh
docker exec clab-vxlan-evpn-mh-leaf3 sh /tmp/leaf3.sh
docker exec clab-vxlan-evpn-mh-spine sh /tmp/spine.sh
docker exec clab-vxlan-evpn-mh-host1 sh /tmp/host1.sh
docker exec clab-vxlan-evpn-mh-host2 sh /tmp/host2.sh
docker exec clab-vxlan-evpn-mh-host3 sh /tmp/host3.sh 3
```

## 2. 接口、地址和关键配置

| Node  | 角色 | Underlay | Overlay / ES |
|-------|------|----------|--------------|
| spine | RR | 10.0.1.2 / 10.0.2.2 / 10.0.3.2 | 无 |
| leaf1 | VTEP + MH | 10.0.1.1，lo 1.1.1.1 | eth2 ESI，VLAN10↔VNI10 |
| leaf2 | VTEP + MH | 10.0.2.1，lo 2.2.2.2 | eth2 同一 ESI；eth3 单归 host2 |
| [leaf3](scripts/leaf3.sh) | 远端 VTEP | eth1 10.0.3.1，lo 3.3.3.3 | eth2 单归 Host3，无本地 ESI |
| host1 | 双归 | — | bond0.10 192.168.1.1/24；test11 192.168.1.11/24 |
| host2 | 单归 | — | eth1.10 192.168.1.2/24 |
| host3 | 远端单归 | — | eth1.10 192.168.1.3/24 |

### Spine 与 Leaf：两个地址族共用一条 iBGP 会话

| 链路 | 端点一 | 端点二 |
|---|---|---|
| 上联 1 | Leaf1 eth1 · 10.0.1.1/30 | Spine eth1 · 10.0.1.2/30 |
| 上联 2 | Leaf2 eth1 · 10.0.2.1/30 | Spine eth2 · 10.0.2.2/30 |
| 上联 3 | Leaf3 eth1 · 10.0.3.1/30 | Spine eth3 · 10.0.3.2/30 |
| 远端单归 | Leaf3 eth2 | Host3 eth1 |
| 双归成员 1 | Leaf1 eth2 → bond0 | Host1 eth1 → bond0 |
| 双归成员 2 | Leaf2 eth2 → bond0 | Host1 eth2 → bond0 |
| 单归 | Leaf2 eth3 | Host2 eth1 |

[Spine](scripts/spine.sh) 的 Router ID 是 `10.0.1.2`。三台 Leaf 使用 `eth1` 的直连地址与 Spine 在 AS 65000 建邻，**不是用 VTEP Loopback 建邻**。

- **IPv4 Unicast**：Leaf 宣告各自的 `/32`，Spine 对三个 RR Client 配置 `next-hop-self force`。Leaf1/2 之间另有静态路由；Leaf3 的 VTEP 可达性由 BGP 提供。
- **L2VPN EVPN**：Spine 反射 EVPN 路由，保留原始 VTEP 下一跳。Leaf 用 `advertise-all-vni` 发布本地 VNI。Spine 不配置租户 VNI，不解封装业务报文。

以下是 [Leaf1](scripts/leaf1.sh) 的 FRR 配置节选。[Leaf2](scripts/leaf2.sh) 对应使用 `2.2.2.2/32`、`10.0.2.1/30` 和邻居 `10.0.2.2`。

```text
interface eth1
 ip address 10.0.1.1/30
 evpn mh uplink
!
interface bond0
 evpn mh es-id 1
 evpn mh es-sys-mac 44:38:39:ff:00:01
!
router bgp 65000
 bgp router-id 1.1.1.1
 no bgp default ipv4-unicast
 neighbor 10.0.1.2 remote-as 65000
 neighbor 10.0.1.2 update-source eth1
 address-family ipv4 unicast
  network 1.1.1.1/32
  neighbor 10.0.1.2 activate
 exit-address-family
 address-family l2vpn evpn
  neighbor 10.0.1.2 activate
  advertise-all-vni
 exit-address-family
```

### 双归接入：LACP 和 ESI 分别解决什么问题？

两台 Leaf 分别创建自己的 `bond0`，每台只加入本地 `eth2`。下面两条命令在两端相同：

```sh
ip link add bond0 type bond mode 802.3ad miimon 100 lacp_rate fast
ip link set dev bond0 type bond ad_actor_system 44:38:39:ff:00:01
```

1. **面向服务器**：[Host1](scripts/host1.sh) 看到相同的 LACP 对端系统标识，两个成员可以加入同一个活动聚合组。IP 配在 `bond0.10`，不配在物理成员口。
2. **面向 EVPN**：两端的 `es-sys-mac` 和 `es-id` 生成同一个 10 字节 ESI：`03:44:38:39:ff:00:01:00:00:01`。其中 `03` 表示 MAC 型 ESI，中间 6 字节为系统 MAC，最后 3 字节为本地标识 `1`。
3. **面向网桥**：`br0` 开启 VLAN 过滤。`bond0` 和 Leaf2 的 `eth3` 承载带标签的 VLAN 10；`vxlan10` 在桥上对应 VLAN 10，配置 `pvid untagged`。VXLAN 端口使用 `nolearning`，由控制面下发远端 MAC 映射。[Host2](scripts/host2.sh) 只使用 `eth1.10`，没有聚合接口。

## 3. 控制面：EVPN Route Type 1–5

| 路由 | 在本实验中如何识别 | 用途 |
|---|---|---|
| Type 1 · Ethernet A-D per EVI | `[1]:[0]:[ESI]`，RT `65000:10` | 宣告该 ES 在 VNI 10 中可经本 Leaf 到达，为 Aliasing 提供候选路径 |
| Type 1 · Ethernet A-D per ES | `[1]:[4294967295]:[ESI]`，`ESI-label-Rt:AA` | `0xFFFFFFFF` 表示整个 ES；AA 表示双活。撤销该路径可触发批量失效 |
| Type 2 · MAC/IP | `[2]:[0]:[48]:[MAC]` | 通告主机 MAC，可选携带 IP。Host1 带非零 ESI，Host2 为单归，ESI 为零 |
| Type 3 · IMET | `[3]:[0]:[32]:[1.1.1.1]` 或 `2.2.2.2` | 发现 VNI 10 成员，建立广播、未知单播和组播（BUM）入口复制列表 |
| Type 4 · Ethernet Segment | `[4]:[ESI]:[32]:[发起设备 IP]` | 发现同一 ES 的成员，为指定转发者（DF）选举提供参数 |
| Type 5 · IP Prefix | 未使用 | 本实验没有租户三层前缀通告；VTEP 的 `/32` 属于 IPv4 Unicast |

**Type 4 与 DF。** 两端的 `ES-Import-Rt:44:38:39:ff:00:01` 匹配。一次实测中两端均通告 `DF: (alg: 2, pref: 32767)`，Leaf1 显示 `LR`，Leaf2 显示 `LRN`。`L` 表示本地连接，`R` 表示发现远端成员，`N` 表示 Non-DF。DF 控制从 VXLAN 网络向该 ES 下发的 BUM 流量，不决定 Host1 的上行哈希。水平分割则用于防止来自该 ES 的报文绕回原 ES。

**Type 1 与 Type 2。** Leaf3 用 Host1 的 Type 2 找到 ESI，再关联 VNI 10 中两端的 Type 1 路由，得到两个候选 VTEP。第 6 节通过临时抑制一侧 Type 2 排除“两台 Leaf 各发布一条 MAC 路由”的干扰。

## 4. 数据面：同一次 ping 为什么不一定经过 VXLAN？

Host1 使用 `layer2` 哈希。双活表示两个端口都可以收发，并不意味着同一对 MAC 的 ICMP 请求会轮流使用两条链路。

![Host1 到 Host2 的本地桥接与跨 VTEP 转发，以及 VXLAN 封装层次](vxlan-encapsulation.svg)

### 路径 A：Host1 选择 eth2，Leaf2 本地桥接

一次实测中，已知单播请求从 Leaf2 `eth2` 进入，经 `bond0` 和 `br0` 从 `eth3` 发给 Host2；应答从 `eth3` 返回 `bond0`。Leaf2 当时是 Non-DF，仍可转发这些单播帧。若 Host2 的 MAC 已老化，首个未知单播还可能经 `vxlan10` 泛洪，不能把这份副本当成后续已知单播的必经路径。

### 路径 B：Host1 选择 eth1，Leaf1 跨隧道转发

1. Leaf2 从 `eth3` 学到 Host2 的 MAC，发布 Type 2；Spine 反射给 Leaf1。即使之前的业务只经过 Leaf2，Leaf1 也可以提前安装该 MAC。
2. Leaf1 在 VLAN 10 中查到远端 MAC，使用 VNI 10、UDP 目的端口 4789 封装，外层 IP 从 `1.1.1.1` 到 `2.2.2.2`。
3. Spine 只根据外层 IP 转发并重写逐跳以太网头。Leaf2 解封装，在本地 VLAN 10 中经 `eth3` 发给 Host2。两台主机同网段，内层 MAC 是主机 MAC，不是 Router MAC。
4. 回程可通过 Leaf2 本地 `bond0` 直接到 Host1，不要求与去程对称。图中路径 B 是封装示意，不代表每次 ping 都走隧道。

## 5. 复现实验与排查

确认 Host1 的活动聚合组显示 `Number of ports: 2`，且 `Partner Mac Address` 为 `44:38:39:ff:00:01`。仅 ping 通不能证明双活。

```powershell
docker exec clab-vxlan-evpn-mh-host1 cat /proc/net/bonding/bond0
docker exec clab-vxlan-evpn-mh-host1 ping -c 5 192.168.1.2
docker exec clab-vxlan-evpn-mh-host2 ping -c 5 192.168.1.1

docker exec clab-vxlan-evpn-mh-spine vtysh -c "show bgp l2vpn evpn summary" -c "show bgp l2vpn evpn"
docker exec clab-vxlan-evpn-mh-leaf1 vtysh -c "show evpn es"
docker exec clab-vxlan-evpn-mh-leaf2 vtysh -c "show evpn es"
docker exec clab-vxlan-evpn-mh-leaf1 vtysh -c "show evpn es-evi"
docker exec clab-vxlan-evpn-mh-leaf1 vtysh -c "show bgp l2vpn evpn route type macip" -c "show evpn mac vni 10"
docker exec clab-vxlan-evpn-mh-leaf1 bridge fdb show dev vxlan10
docker exec clab-vxlan-evpn-mh-leaf2 bridge fdb show dev eth3
```

正常收敛时 Spine 应有 3 个 EVPN 邻居。Type 2 数量随学习、同步和老化变化。下面是一次运行中 Leaf1 对 Host2 的 FDB 映射，重新部署后 MAC 可能变化：

```text
aa:c1:ab:1c:9a:11 vlan 10 extern_learn master br0
aa:c1:ab:1c:9a:11 dst 2.2.2.2 self extern_learn
```

| 现象 | 优先检查 |
|---|---|
| ping 通但活动成员只有 1 个 | 两端 LACP Partner MAC、Key 和 Host1 成员的 Aggregator ID 是否一致 |
| Leaf1/2 的 `show evpn es` 只有 L，没有 R | 检查双归成员的 EVPN 会话、两端 ESI 与 Type 4 的 ES-Import-RT |
| RR 有 Type 2，但 Leaf1 找不到 Host2 | 先触发 Host2 发包，再检查 RT、VNI 10、远端 VTEP 可达性及内核 FDB |
| Docker 重启后只有 eth0 | 仅启动容器不能恢复 Containerlab 链路；确认没有要保留的运行状态后销毁并重新部署 |

## 6. 在 Leaf3 验证 Aliasing 和 Mass Withdrawal

Host1 的 `test11` 是 `bond0.10` 上的 macvlan，MAC 为 `02:00:00:00:10:11`。它在独立 VRF `probe` 中使用 `192.168.1.11/24`，与 Host1 主地址共用同一个 ES。两个不同 MAC 才能观察一次组变更对多条转发表项的影响。

### 一键对照实验

仅在本实验运行。脚本会临时过滤 Leaf1 向 RR 发布的所有 EVPN Type 2，**短暂关闭 Leaf1 的接入口 eth2**，并通过 `finally` 恢复接口和策略。不要并发运行，也不要在测试中强制结束 PowerShell。脚本不改变上联或 RR 的配置。

```powershell
# 在本项目目录运行；当前 WSL2 环境使用兼容模式
.\verify-mh.ps1 -BindFdb
```

**内核兼容限制：** 在 Linux `6.18.58.1-microsoft-standard-WSL2` + FRR 8.5.4 上，Zebra 能创建 ES 下一跳组，但内核拒绝动态 VXLAN MAC 绑定，报 `A nexthop fdb cannot be dynamic`。没有 `nhid` 时，即使 ping 成功，也可能是同一请求被复制到两个 VTEP。支持自动安装的环境直接用 `.\verify-mh.ps1`，缺少绑定时会报错。

`-BindFdb` 在确认远端 MAC → ESI 和 FRR 组存在后，仅在初始或恢复阶段补齐两个测试 MAC 的 `self extern_learn nhid` 绑定，保留至被刷新、手动删除或实验销毁。**不会写入任何组成员，也不在断链期间补写绑定。** 因此可验证 FRR 自动生成和收缩下一跳组，但不能声称 FRR 原生完成了全部 FDB 安装。若重启或老化后绑定丢失，重新运行脚本。若要删除兼容绑定：

```powershell
foreach ($dev in 'bond0.10','test11') {
    $mac = docker exec clab-vxlan-evpn-mh-host1 cat /sys/class/net/$dev/address
    docker exec clab-vxlan-evpn-mh-leaf3 bridge fdb del $mac dev vxlan10 self
}
```

### 观察命令（可在另一个终端执行）

```powershell
docker exec clab-vxlan-evpn-mh-leaf3 vtysh -c "show bgp l2vpn evpn route type 1"
docker exec clab-vxlan-evpn-mh-leaf3 vtysh -c "show bgp l2vpn evpn route type 2"
docker exec clab-vxlan-evpn-mh-leaf3 vtysh -c "show evpn es detail" -c "show evpn mac vni 10"
docker exec clab-vxlan-evpn-mh-leaf3 ip nexthop show
docker exec clab-vxlan-evpn-mh-leaf3 bridge fdb show dev vxlan10
docker exec clab-vxlan-evpn-mh-host3 ping -c 5 192.168.1.1
docker exec clab-vxlan-evpn-mh-host3 ping -c 5 192.168.1.11
```

| 阶段 | Leaf3 的 Type 1 / Type 2 | 同一 ES 组内的 VTEP |
|---|---|---|
| Aliasing | 两条 per-ES、两条 per-EVI；两个测试 MAC 各只保留 Leaf2 的 Type 2 | `1.1.1.1`、`2.2.2.2` |
| Leaf1 eth2 断开 | Leaf1 的 `[1]:[4294967295]` 消失，实测两条 `[1]:[0]` 仍在；两个 MAC 的 Type 2 仍在 | 仅 `2.2.2.2` |
| 恢复 | Leaf1 per-ES 重现，LACP 恢复两个成员，随后移除临时策略 | `1.1.1.1`、`2.2.2.2` |

在 FDB 中找两个 MAC 的 `nhid`，与 `ip nexthop show` 的 `group` 编号对应，再按成员 ID 查 `via`。组 ID 不要硬编码。全零 MAC 的两条 `dst` 是 BUM 复制列表，不能证明 Aliasing。脚本测试每个阶段**收敛后**的连通性，不测切换瞬间的丢包或毫秒级收敛时间。

### 手动断链与恢复（不要与自动测试同时执行）

```powershell
try {
    docker exec clab-vxlan-evpn-mh-leaf1 ip link set eth2 down
    Start-Sleep 5
    docker exec clab-vxlan-evpn-mh-leaf3 vtysh -c "show bgp l2vpn evpn route type 1" -c "show evpn es detail"
    docker exec clab-vxlan-evpn-mh-leaf3 ip nexthop show
} finally {
    docker exec clab-vxlan-evpn-mh-leaf1 ip link set eth2 up
}
```

单独断链未隔离 Type 2，严格对照请使用脚本。若强制中止导致测试策略残留，恢复 `eth2` 后执行：

```powershell
docker exec clab-vxlan-evpn-mh-leaf1 vtysh -c "conf t" -c "router bgp 65000" -c "address-family l2vpn evpn" -c "no neighbor 10.0.1.2 route-map LAB-EAD out" -c "end" -c "conf t" -c "no route-map LAB-EAD" -c "end" -c "clear bgp l2vpn evpn 10.0.1.2 soft out"
```

## 7. 销毁实验

仅在实验结束后从仓库根目录执行。`--cleanup` 会删除本实验的运行目录。

```powershell
docker run --rm --privileged --pid=host --network host `
  -v /var/run/docker.sock:/var/run/docker.sock `
  -v /etc/hosts:/etc/hosts `
  -v "${PWD}:/lab" -w /lab `
  ghcr.io/srl-labs/clab:latest /usr/bin/containerlab destroy -t vxlan-evpn-mh.clab.yml --cleanup
```
