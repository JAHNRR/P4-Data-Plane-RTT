#include <core.p4>
#include <v1model.p4>

#define TABLE_SIZE   65536
#define TIMEOUT_US   500000

/* HEADERS */
header ethernet_t {
    bit<48> dstAddr;
    bit<48> srcAddr;
    bit<16> etherType;
}

header ipv4_t {
    bit<4>  version;
    bit<4>  ihl;
    bit<8>  diffserv;
    bit<16> totalLen;
    bit<16> identification;
    bit<3>  flags;
    bit<13> fragOffset;
    bit<8>  ttl;
    bit<8>  protocol;
    bit<16> hdrChecksum;
    bit<32> srcAddr;
    bit<32> dstAddr;
}

header tcp_t {
    bit<16> srcPort;
    bit<16> dstPort;
    bit<32> seqNo;
    bit<32> ackNo;
    bit<4>  dataOffset;
    bit<3>  res;
    bit<9>  flags;
    bit<16> window;
    bit<16> checksum;
    bit<16> urgentPtr;
}

struct headers_t {
    ethernet_t ethernet;
    ipv4_t     ipv4;
    tcp_t      tcp;
}

struct metadata_t {
    bit<16> fid;
    bit<16> idx;
    bit<32> eACK;
    bit<16> payload_len;
    bit<1>  is_outgoing;
    bit<48> rtt_sample;
}

/* PARSER */
parser MyParser(packet_in pkt,
                out headers_t hdr,
                inout metadata_t meta,
                inout standard_metadata_t std_meta) {

    state start {
        pkt.extract(hdr.ethernet);
        transition select(hdr.ethernet.etherType) {
            0x0800: parse_ipv4;
            default: accept;
        }
    }

    state parse_ipv4 {
        pkt.extract(hdr.ipv4);
        transition select(hdr.ipv4.protocol) {
            6: parse_tcp;
            default: accept;
        }
    }

    state parse_tcp {
        pkt.extract(hdr.tcp);
        transition accept;
    }
}

/* VERIFY */
control MyVerifyChecksum(inout headers_t hdr, inout metadata_t meta) {
    apply { }
}

/* INGRESS */
control MyIngress(inout headers_t hdr,
                  inout metadata_t meta,
                  inout standard_metadata_t std_meta) {

    register<bit<48>>(TABLE_SIZE) rtt_ts_table;
    register<bit<48>>(TABLE_SIZE) rtt_result;

    /* ---------- REQUIRED ACTIONS (FIXED) ---------- */
    action ipv4_forward(bit<48> dstAddr, bit<9> port) {
    hdr.ethernet.dstAddr = dstAddr;
    std_meta.egress_spec = port;
}

    action drop() {
        mark_to_drop(std_meta);
    }

    /* ---------- TABLE (FIXED POSITION) ---------- */
    table ipv4_lpm {
        key = {
            hdr.ipv4.dstAddr: lpm;
        }
        actions = {
            ipv4_forward;
            drop;
            NoAction;
        }
        size = 1024;
        default_action = drop();
    }

    /* ---------- YOUR ORIGINAL LOGIC ---------- */

    action compute_fid() {
        hash(meta.fid,
     HashAlgorithm.crc16,
     (bit<16>)0,
     {
    (hdr.ipv4.srcAddr < hdr.ipv4.dstAddr) ? hdr.ipv4.srcAddr : hdr.ipv4.dstAddr,
    (hdr.ipv4.srcAddr < hdr.ipv4.dstAddr) ? hdr.ipv4.dstAddr : hdr.ipv4.srcAddr,
    (hdr.tcp.srcPort < hdr.tcp.dstPort) ? hdr.tcp.srcPort : hdr.tcp.dstPort,
    (hdr.tcp.srcPort < hdr.tcp.dstPort) ? hdr.tcp.dstPort : hdr.tcp.srcPort,
    hdr.ipv4.protocol
},
     (bit<16>)65535);

       
       
    }

    action store_timestamp() {
        bit<16> ip_hdr_bytes  = (bit<16>)(hdr.ipv4.ihl) << 2;
        bit<16> tcp_hdr_bytes = (bit<16>)(hdr.tcp.dataOffset) << 2;
        meta.payload_len = hdr.ipv4.totalLen - ip_hdr_bytes - tcp_hdr_bytes;

        if (meta.payload_len == 0) {
            meta.eACK = hdr.tcp.seqNo + 1;
        } else {
            meta.eACK = hdr.tcp.seqNo + (bit<32>)meta.payload_len;
        }

        meta.idx = meta.fid ^ (bit<16>)meta.eACK;

        rtt_ts_table.write((bit<32>)meta.idx,
                           (bit<48>)std_meta.ingress_global_timestamp);

        log_msg("STORE ");
    }

    action compute_rtt() {
        meta.idx = meta.fid ^ (bit<16>)hdr.tcp.ackNo;

        bit<48> stored_ts;
        rtt_ts_table.read(stored_ts, (bit<32>)meta.idx);

        bit<48> now = (bit<48>)std_meta.ingress_global_timestamp;
 

        if (stored_ts != 0 && (now - stored_ts) < (bit<48>)TIMEOUT_US) {
            meta.rtt_sample = now - stored_ts;

            rtt_result.write((bit<32>)meta.fid, meta.rtt_sample);
            rtt_ts_table.write((bit<32>)meta.idx, 0);

            log_msg("RTT : {}", { meta.rtt_sample });
        }
    }

    /* ---------- APPLY ---------- */

 apply {
    if (hdr.ipv4.isValid() && hdr.tcp.isValid()) {

        // 🔥 ADD THIS
        if ((hdr.tcp.flags & 0x10) != 0) {
    meta.is_outgoing = 0;   // ACK
} else {
    meta.is_outgoing = 1;   // DATA
}

        compute_fid();

        if (meta.is_outgoing == 1) {
            store_timestamp();
        } else {
            compute_rtt();
        }
    }

    if (hdr.ipv4.isValid()) {
        ipv4_lpm.apply();
    }
}
}

/* EGRESS */
control MyEgress(inout headers_t hdr,
                 inout metadata_t meta,
                 inout standard_metadata_t std_meta) {
    apply { }
}

/* CHECKSUM */
control MyComputeChecksum(inout headers_t hdr, inout metadata_t meta) {
    apply { }
}

/* DEPARSER */
control MyDeparser(packet_out pkt, in headers_t hdr) {
    apply {
        pkt.emit(hdr.ethernet);
        pkt.emit(hdr.ipv4);
        pkt.emit(hdr.tcp);
    }
}

/* SWITCH */
V1Switch(
    MyParser(),
    MyVerifyChecksum(),
    MyIngress(),
    MyEgress(),
    MyComputeChecksum(),
    MyDeparser()
) main;