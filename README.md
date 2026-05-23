# Data-Plane RTT Measurement in P4 on BMv2/Mininet

This report presents the design and implementation of a P4-based, in-switch RTT sampling mechanism deployed on BMv2 and exercised through Mininet. The implementation extends a basic IPv4 forwarding pipeline with TCP-aware register operations to estimate round-trip time from packet events observed at ingress. 

The testbed was created from the P4 tutorials environment on Ubuntu 24.04, where dependencies such as `p4c`, `behavioral-model (bmv2)`, and `mininet` are preinstalled. Experimental runs confirm that forwarding behavior is correct and RTT samples are produced, while also revealing practical limitations in TCP packet classification and host-side application setup.

![Network Topology](images/Picture1.png)

---

## Environment and Setup

### Base Platform
The work was developed in the P4 tutorials repository on an Ubuntu 24.04 virtual machine with the standard P4 toolchain available.

### Core Components
* **P4 compiler:** `p4c`
* **Software switch target:** `bmv2` (`simple_switch` / P4Runtime setup)
* **Network emulator:** `mininet`
* **Runtime configuration:** per-switch JSON files

### Execution Workflow
The project startup process is:
1.  `make clean`
2.  `make run`
3.  Open host terminals from Mininet CLI:
    ```bash
    mininet> xterm h1
    mininet> xterm h2
    ```
4.  Start a receiver on `h1` and initiate traffic from `h2` toward `10.0.1.1`.

This procedure matches the expected development and validation flow of the tutorial framework.

---

## Topology Description

**Topology file:** `pod-topo/topology.json`

![Network Topology](images/Picture2.png)

### Hosts
* `h1`: `10.0.1.1/24`, MAC `08:00:00:00:01:11`
* `h2`: `10.0.2.2/24`, MAC `08:00:00:00:02:22`
* `h3`: `10.0.3.3/24`, MAC `08:00:00:00:03:33`
* `h4`: `10.0.4.4/24`, MAC `08:00:00:00:04:44`

*Each host is configured with a default gateway route.*

### Switches
* `s1` (runtime: `pod-topo/s1-runtime.json`)
* `s2` (runtime: `pod-topo/s2-runtime.json`)
* `s3` (runtime: `pod-topo/s3-runtime.json`)
* `s4` (runtime: `pod-topo/s4-runtime.json`)

---

## Implementation Overview

**Primary data-plane program:** `basic.p4`

### Parser and Headers
The parser extracts:
* Ethernet
* IPv4 (only for EtherType `0x0800`)
* TCP (only for IPv4 protocol `6`)

### Forwarding Logic
Ingress table `ipv4_lpm` performs destination-based forwarding with:
* **Match key:** `hdr.ipv4.dstAddr` (LPM)
* **Actions:** `ipv4_forward`, `drop`, `NoAction`
* **Default action:** `drop`

Switch runtime files preload table entries for all host destinations.

### RTT State Tracking
Two registers are used:
* `rtt_ts_table` (timestamp cache)
* `rtt_result` (per-flow RTT sample storage)

Metadata fields support tracking (`fid`, `idx`, `eACK`, payload length, direction, sample).

### Flow Identifier
`compute_fid()` hashes a normalized 5-tuple-like key where IPs and TCP ports are ordered (min/max), yielding a symmetric flow id across both traffic directions.

### Timestamp Store Phase
`store_timestamp()` computes expected ACK (`eACK`) from sequence number plus inferred payload length (or `+1` for no payload), then stores ingress timestamp in `rtt_ts_table` at index derived from `fid` and `eACK`.

### RTT Compute Phase
`compute_rtt()` derives an index from `fid` and observed ACK number, reads stored timestamp, computes `now - stored_ts`, and writes the sample to `rtt_result` if valid and within timeout.

---

## Experimental Procedure

Representative validation flow:
1.  Build/run topology (`make clean`, `make run`)
![Terminal outputs](images/Picture3.png)

2.  Open host terminals (`xterm h1`, `xterm h2`)
![Terminal outputs](images/Picture4.png)

3.  Run listener on `h1` and Run sender/client on `h2` targeting `10.0.1.1`
4.  Inspect:
    * BMv2 logs under `logs/`
    ![Terminal outputs](images/Picture5.png)
    * Packet traces under `pcaps/`
    * P4 `log_msg()` outputs for `STORE` and `RTT`

---

## Results and Observations

### RTT Calculated in ms
The following table highlights the recorded values:

| Sender | Receiver | RTT (in ms) |
| :--- | :--- | :--- |
| h4 | h1 | 93625 |
| h3 | h1 | 15957 |
| h2 | h1 | 14497 |

![Network Topology](images/Picture6.png)

---

## What Was Used to Implement the Solution
* `basic.p4` for parser, forwarding, and RTT logic
* `pod-topo/topology.json` for Mininet network construction
* Per-switch runtime JSONs for LPM rule installation
* Mininet host terminals for traffic generation and observation
* BMv2 logs and pcap files for behavior validation

---

## Reproducibility Checklist
* [ ] Use the prepared Ubuntu 24.04 VM with P4 dependencies installed.
* [ ] From project root, run `make clean` then `make run`.
* [ ] Open `xterm h1` and `xterm h2` in Mininet.
* [ ] Start listener on `h1`, client on `h2` targeting `10.0.1.1`.
* [ ] Verify forwarding and RTT logs under `logs/` and packets under `pcaps/`.