#!/usr/bin/env python3
"""Emit the Mosey `bix` start config (MoseyApp class bix) as protobuf bytes for moseyctl.

Schema (from bix.java, MoseyApp 27391):
  1 c bool      dual-band-simultaneous-supported
  2 d int32     sta channel freq
  3 e bool      channel_hopping
  4 f bool      driver_ampdu
  5 g bool      daemon_amsdu
  6 h bool      rate_adaptation
  7 i enum      amsdu size mode
  8 j repeated  targeted utilizations (packed enum)
  9 k int32     channel bandwidth: 0=20 1=40 2=80 3=160 4=320 (-1 invalid)
 10 l int32     max_reschedule_interval_sec
 11 m int32     max_clock_skew_msec
 12 n int32     channel_hopping_request_latency_msec
 13 o int32     poll_tsf_interval_sec
 14 p int32     min_slots_per_channel
 15 q repeated  ChannelBandPair { 1 band, 2 channel }

Usage:
  mkbix.py [--bw N] [--hopping] [--dual] [--pair BAND:CHANNEL ...] [--raw-field N=V ...]
Prints lowercase hex on stdout; pass it to `moseyctl start/run ... <hex>`.
"""
import argparse


def varint(v):
    if v < 0:
        v &= (1 << 64) - 1
    out = bytearray()
    while True:
        b = v & 0x7F
        v >>= 7
        if v:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def tag(field, wt):
    return varint((field << 3) | wt)


def i32(field, v):
    return tag(field, 0) + varint(v)


def boolean(field, v):
    return tag(field, 0) + varint(1 if v else 0)


def msg(field, body):
    return tag(field, 2) + varint(len(body)) + body


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bw", type=int, default=2, help="channel bandwidth enum (default 80MHz=2)")
    ap.add_argument("--hopping", action="store_true", help="set channel_hopping (field 3)")
    ap.add_argument("--dual", action="store_true", help="set is_dbs_supported (field 1)")
    ap.add_argument("--pair", action="append", default=[], metavar="BAND:CHANNEL")
    ap.add_argument("--raw-field", action="append", default=[], metavar="NUM=VAL")
    a = ap.parse_args()

    out = b""
    if a.dual:
        out += boolean(1, True)
    if a.hopping:
        out += boolean(3, True)
    out += i32(9, a.bw)
    for spec in a.raw_field:
        n, v = spec.split("=")
        out += i32(int(n), int(v))
    for spec in a.pair:
        band, ch = (int(x) for x in spec.split(":"))
        out += msg(15, i32(1, band) + i32(2, ch))
    print(out.hex())


if __name__ == "__main__":
    main()
