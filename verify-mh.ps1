param([switch]$BindFdb)
$ErrorActionPreference = 'Stop'

function Node($name) {
    $output = docker exec "clab-vxlan-evpn-mh-$name" @args
    if ($LASTEXITCODE -or ($output -match '^% ')) { throw "$name $args : $output" }
    $output
}

function Wait-State($name, [scriptblock]$check) {
    $deadline = (Get-Date).AddSeconds(60)
    while (-not (& $check)) {
        if ((Get-Date) -gt $deadline) { throw "Timeout: $name" }
        Start-Sleep 2
    }
    Write-Host "PASS: $name"
}

$esi = '03:44:38:39:ff:00:01:00:00:01'
$macs = @((Node host1 cat /sys/class/net/bond0.10/address), (Node host1 cat /sys/class/net/test11/address))
function Check-Group($expected) {
    $nh = Node leaf3 ip -j nexthop show | ConvertFrom-Json
    $members = ($nh | Where-Object id -eq $groupId).group.id
    $ips = ($nh | Where-Object { $members -contains $_.id } | Sort-Object gateway).gateway
    ($ips -join ',') -eq $expected
}

function Check-Routes($failed) {
    $ead = Node leaf3 vtysh -c 'show bgp l2vpn evpn route type 1'
    $perES = @($ead -match "\[1\]:\[4294967295\]:\[$esi\]")
    $perEvi = @($ead -match "\[1\]:\[0\]:\[$esi\]")
    if ($perES.Count -ne (2 - [int]$failed) -or $perEvi.Count -ne 2) { return $false }
    $routes = (Node leaf3 vtysh -c 'show bgp l2vpn evpn route type 2') -join "`n"
    $table = Node leaf3 vtysh -c 'show evpn mac vni 10'
    foreach ($mac in $macs) {
        if ([regex]::Matches($routes, "\[$mac\]").Count -ne 1 -or
            $routes -notmatch "\[$mac\]\s+2\.2\.2\.2\s" -or
            -not ($table -match "^$mac\s+remote\s+$esi")) { return $false }
    }
    if ($failed) { return Check-Group '2.2.2.2' }
    Check-Group '1.1.1.1,2.2.2.2'
}

function Show-Phase([switch]$AllowBind) {
    Node leaf3 vtysh -c 'show evpn es detail'
    Node leaf3 ip nexthop show | Select-String 'fdb' | ForEach-Object Line
    $fdb = Node leaf3 bridge fdb show dev vxlan10
    foreach ($mac in $macs) {
        $row = $fdb -match "^$mac nhid $groupId "
        if (!$row -and $BindFdb -and $AllowBind) {
            $table = Node leaf3 vtysh -c 'show evpn mac vni 10'
            if (!($table -match "^$mac\s+remote\s+$esi")) { throw "No EVPN binding: $mac" }
            Write-Warning "Linux compatibility: binding $mac to FRR group $groupId (retained)"
            Node leaf3 bridge fdb replace $mac dev vxlan10 self extern_learn nhid $groupId
            $row = (Node leaf3 bridge fdb show dev vxlan10) -match "^$mac nhid $groupId "
        }
        if (!$row) { throw "$mac missing nhid $groupId. See README: -BindFdb" }
        $row
    }
    foreach ($ip in '192.168.1.1','192.168.1.11') {
        $ping = Node host3 ping -c 3 -W 2 $ip
        $ping
        if (!($ping -match '^3 packets transmitted, 3 packets received, 0% packet loss')) {
            throw "Loss or duplicates: $ip"
        }
    }
}

function Dual-Up {
    (Node host1 cat /proc/net/bonding/bond0) -match 'Number of ports: 2'
}

Wait-State 'both LACP ports' { Dual-Up }
$config = Node leaf1 vtysh -c 'show running-config'
if ($config -match 'LAB-EAD|neighbor 10\.0\.1\.2 route-map .* out') { throw 'Existing Leaf1 policy; aborting' }
foreach ($dev in 'bond0.10','test11') {
    Node host1 ping -I $dev -c 2 -W 2 192.168.1.3
}
$es = Node leaf3 vtysh -c 'show evpn es detail'
if (!(($es -join "`n") -match 'Nexthop group: (\d+)')) { throw 'No remote ES group' }
$groupId = [int]$Matches[1]
Wait-State 'dual VTEP group' { Check-Group '1.1.1.1,2.2.2.2' }

try {
    Node leaf1 vtysh -c 'conf t' -c 'route-map LAB-EAD deny 10' -c 'match evpn route-type macip' -c 'exit' -c 'route-map LAB-EAD permit 100' -c 'exit' -c 'router bgp 65000' -c 'address-family l2vpn evpn' -c 'neighbor 10.0.1.2 route-map LAB-EAD out' -c 'end' -c 'clear bgp l2vpn evpn 10.0.1.2 soft out'
    Wait-State 'Aliasing: one Type 2 per MAC via Leaf2, two VTEPs' { Check-Routes $false }
    Show-Phase -AllowBind
    try {
        Node leaf1 ip link set eth2 down
        Wait-State 'Mass Withdrawal: two MACs retained, only Leaf2 in group' { Check-Routes $true }
        Show-Phase
    } finally {
        Node leaf1 ip link set eth2 up
    }
    Wait-State 'dual VTEPs restored' { (Dual-Up) -and (Check-Routes $false) }
} finally {
    Node leaf1 vtysh -c 'conf t' -c 'router bgp 65000' -c 'address-family l2vpn evpn' -c 'no neighbor 10.0.1.2 route-map LAB-EAD out' -c 'end' -c 'conf t' -c 'no route-map LAB-EAD' -c 'end' -c 'clear bgp l2vpn evpn 10.0.1.2 soft out'
}
Wait-State 'normal dual-active forwarding group' { (Dual-Up) -and (Check-Group '1.1.1.1,2.2.2.2') }
Show-Phase -AllowBind
