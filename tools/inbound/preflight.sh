#!/system/bin/sh
# Read-only pre-flight for the Wondertap driver/wonder modules.
for s in \
  __page_frag_cache_drain stack_trace_print stack_trace_save_tsk \
  page_frag_alloc_align page_frag_free dev_open \
  regulatory_set_wiphy_regd_sync cfg80211_tid_to_link_map_change \
  ieee80211_tx_status_ext wiphy_to_ieee80211_hw ieee80211_alloc_hw_nm \
  get_wiphy_regdom ieee80211_register_hw ieee80211_tx_dequeue \
  ieee80211_txq_get_depth ieee80211_vif_to_wdev ieee80211_rx_napi \
  dev_set_mtu ieee80211_return_txq ieee80211_next_txq \
  ieee80211_txq_schedule_start ieee80211_free_hw \
  ieee80211_unregister_hw; do
  n=$(awk -v s="$s" '$3==s' /proc/kallsyms | wc -l)
  echo "$n $s"
done
echo "--- modules"
lsmod | grep -E 'qca6490|wonder'
echo "--- stock"
ls -l /vendor_dlkm/lib/modules/qca_cld3_qca6490.ko 2>/dev/null
echo "--- wifi"
cmd wifi status | head -2
echo "--- phys"
ls /sys/class/ieee80211/ 2>/dev/null
echo "--- links"
iw dev 2>/dev/null | grep -E '^phy|Interface'
