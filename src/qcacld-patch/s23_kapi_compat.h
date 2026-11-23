/* S23 (SM-S911B / kalama / 5.15.197) kernel-API compatibility for the S24 (SM-S928B / 6.1)
 * qcacld-3.0 tree: the eight kernel symbols the S24 host code imports that the 5.15 vendor
 * kernel does not publish with a CRC the phone's module set knows about.
 *
 * Included explicitly - not with -include - by the six files that use one of the replacements, at
 * the end of their include block (`-I<tree>/core/pld/src`, inserted by
 * src/qcacld-patch/s23_kapi_callsites.py, which also renames the call sites to the s23_compat_*
 * names so nothing here can collide with the 5.15 prototype of the same name).
 *
 * Why not -include (the s23_cnss_compat.h mechanism): this header needs <linux/mm.h>,
 * <linux/netdevice.h> and <linux/sched.h>, which pull in <linux/printk.h>; its default
 * `#define pr_fmt(fmt) fmt` then collides with the per-file `#define pr_fmt` of ordinary qcacld
 * sources (first hit: core/pld/src/pld_common.c, "pr_fmt macro redefined"). Limiting the header to
 * the files that need it keeps that side effect out of the other ~700 objects.
 *
 * Why not import the 5.15 symbols directly: six of the eight *do* exist in this 5.15 tree
 * (page_frag_alloc_align, page_frag_free, __page_frag_cache_drain -- mm/page_alloc.c;
 * stack_trace_print, stack_trace_save_tsk -- kernel/stacktrace.c; dev_open -- net/core/dev.c)
 * but none of them is imported or exported by any of the phone's 366 shipped modules, so the
 * phone-derived Module.symvers has no CRC for them, and with CONFIG_MODVERSIONS a module that imports a symbol without a matching
 * __versions entry is not loadable without --force. cfg80211_tid_to_link_map_change is 6.1+ /
 * 11be-only and does not exist at all in 5.15. Every replacement below therefore resolves
 * entirely inside the module or through a symbol whose CRC the phone-side gate already knows
 * (__alloc_pages 0x58b04525, __free_pages 0x5157c749, __put_page 0xcba94ed2,
 * regulatory_set_wiphy_regd 0x027a34d8, dump_stack 0x6b2dc060, rtnl_is_locked, rtnl_lock).
 */
#ifndef S23_KAPI_COMPAT_H
#define S23_KAPI_COMPAT_H

#include <linux/kconfig.h>	/* autoconf.h + IS_ENABLED: keep this header position-independent */
#include <linux/types.h>
#include <linux/errno.h>
#include <linux/sched.h>	/* current, struct task_struct */
#include <linux/mm.h>		/* struct page_frag_cache, __alloc_pages/__free_pages, page_ref_* */
#include <linux/netdevice.h>	/* struct net_device, IFF_UP, netif_device_present */
#include <linux/rtnetlink.h>	/* ASSERT_RTNL */

/* ---------------------------------------------------------------------------------------------
 * 1) page-frag allocator: page_frag_alloc_align / page_frag_alloc / page_frag_free /
 *    __page_frag_cache_drain are 6.1 names (QDF_FRAG_CACHE_SUPPORT path used by wbuff and the
 *    TX-monitor-2.0 path). The bodies below are this kernel's own mm/page_alloc.c
 *    implementation (5.15.197), verbatim except for the two calls a module cannot make:
 *    alloc_pages_node() -> __alloc_pages() and free_the_page() -> __free_pages() with the
 *    refcount fixup explained in s23_compat_free_the_page().
 * ------------------------------------------------------------------------------------------- */

/* free_the_page() is not exported. Callers arrive here after the last page reference has
 * already been dropped (page_ref_sub_and_test()/put_page_testzero() returned true), while
 * __free_pages() drops a reference of its own -- restore one so the page really is freed
 * instead of leaking on a refcount-underflow warning. */
static inline void s23_compat_free_the_page(struct page *page, unsigned int order)
{
	if (!page_ref_count(page))
		set_page_count(page, 1);
	__free_pages(page, order);
}

static inline struct page *
s23_compat_page_frag_cache_refill(struct page_frag_cache *nc, gfp_t gfp_mask)
{
	struct page *page = NULL;
	gfp_t gfp = gfp_mask;

#if (PAGE_SIZE < PAGE_FRAG_CACHE_MAX_SIZE)
	gfp_mask |= __GFP_COMP | __GFP_NOWARN | __GFP_NORETRY | __GFP_NOMEMALLOC;
	page = __alloc_pages(gfp_mask, PAGE_FRAG_CACHE_MAX_ORDER, NUMA_NO_NODE, NULL);
	nc->size = page ? PAGE_FRAG_CACHE_MAX_SIZE : PAGE_SIZE;
#endif
	if (unlikely(!page))
		page = __alloc_pages(gfp, 0, NUMA_NO_NODE, NULL);

	nc->va = page ? page_address(page) : NULL;

	return page;
}

static inline void *
s23_compat_page_frag_alloc_align(struct page_frag_cache *nc, unsigned int fragsz,
				 gfp_t gfp_mask, unsigned int align_mask)
{
	unsigned int size = PAGE_SIZE;
	struct page *page;
	int offset;

	if (unlikely(!nc->va)) {
refill:
		page = s23_compat_page_frag_cache_refill(nc, gfp_mask);
		if (!page)
			return NULL;

#if (PAGE_SIZE < PAGE_FRAG_CACHE_MAX_SIZE)
		/* if size can vary use size else just use PAGE_SIZE */
		size = nc->size;
#endif
		/* Even if we own the page, we do not use atomic_set().
		 * This would break get_page_unless_zero() users.
		 */
		page_ref_add(page, PAGE_FRAG_CACHE_MAX_SIZE);

		/* reset page count bias and offset to start of new frag */
		nc->pfmemalloc = page_is_pfmemalloc(page);
		nc->pagecnt_bias = PAGE_FRAG_CACHE_MAX_SIZE + 1;
		nc->offset = size;
	}

	offset = nc->offset - fragsz;
	if (unlikely(offset < 0)) {
		page = virt_to_page(nc->va);

		if (!page_ref_sub_and_test(page, nc->pagecnt_bias))
			goto refill;

		if (unlikely(nc->pfmemalloc)) {
			s23_compat_free_the_page(page, compound_order(page));
			goto refill;
		}

#if (PAGE_SIZE < PAGE_FRAG_CACHE_MAX_SIZE)
		/* if size can vary use size else just use PAGE_SIZE */
		size = nc->size;
#endif
		/* OK, page count is 0, we can safely set it */
		set_page_count(page, PAGE_FRAG_CACHE_MAX_SIZE + 1);

		/* reset page count bias and offset to start of new frag */
		nc->pagecnt_bias = PAGE_FRAG_CACHE_MAX_SIZE + 1;
		offset = size - fragsz;
		if (unlikely(offset < 0))
			return NULL;
	}

	nc->pagecnt_bias--;
	offset &= align_mask;
	nc->offset = offset;

	return nc->va + offset;
}

/* 6.1's skbuff.h inline wrapper; the S24 call sites use this name, so keep it. */
static inline void *
s23_compat_page_frag_alloc(struct page_frag_cache *nc, unsigned int fragsz, gfp_t gfp_mask)
{
	return s23_compat_page_frag_alloc_align(nc, fragsz, gfp_mask, ~0u);
}

static inline void s23_compat_page_frag_free(void *addr)
{
	struct page *page = virt_to_head_page(addr);

	if (unlikely(put_page_testzero(page)))
		s23_compat_free_the_page(page, compound_order(page));
}

static inline void s23_compat_page_frag_cache_drain(struct page *page, unsigned int count)
{
	if (page_ref_count(page) && page_ref_sub_and_test(page, count))
		s23_compat_free_the_page(page, compound_order(page));
}

/* ---------------------------------------------------------------------------------------------
 * 2) dev_open(): exported by 5.15 but with no CRC in the phone-derived symvers. Replicates
 *    __dev_open()/dev_open() from net/core/dev.c without the NETDEV_PRE_UP/NETDEV_UP notifier
 *    calls (call_netdevice_notifiers is likewise not resolvable); the only user is the
 *    wondertap adapter, which must already hold RTNL.
 * ------------------------------------------------------------------------------------------- */
static inline int s23_compat_dev_open(struct net_device *dev,
				      struct netlink_ext_ack *extack)
{
	const struct net_device_ops *ops = dev->netdev_ops;
	int ret = 0;

	if (dev->flags & IFF_UP)
		return 0;

	ASSERT_RTNL();

	if (!netif_device_present(dev))
		return -ENODEV;

	set_bit(__LINK_STATE_START, &dev->state);

	if (ops->ndo_validate_addr)
		ret = ops->ndo_validate_addr(dev);
	if (!ret && ops->ndo_open)
		ret = ops->ndo_open(dev);

	if (ret) {
		clear_bit(__LINK_STATE_START, &dev->state);
	} else {
		dev->flags |= IFF_UP;
		/* no NETDEV_UP / rtmsg_ifinfo(): neither is reachable from a module here */
	}

	return ret;
}

/* dev_set_mtu(): same story (exported by 5.15 net/core/dev.c, imported by no shipped module ->
 * no CRC). Used by wonder.ko (wonder_tx_setup()). Replicates dev_set_mtu_ext()/__dev_set_mtu()
 * without the NETDEV_PRECHANGEMTU/NETDEV_CHANGEMTU notifier calls. */
static inline int s23_compat_dev_set_mtu(struct net_device *dev, int new_mtu)
{
	const struct net_device_ops *ops = dev->netdev_ops;

	if (new_mtu == dev->mtu)
		return 0;
	if (new_mtu < 0 || new_mtu < dev->min_mtu)
		return -EINVAL;
	if (dev->max_mtu > 0 && new_mtu > dev->max_mtu)
		return -EINVAL;
	if (!netif_device_present(dev))
		return -ENODEV;

	if (ops->ndo_change_mtu)
		return ops->ndo_change_mtu(dev, new_mtu);

	dev->mtu = new_mtu;
	return 0;
}

/* ---------------------------------------------------------------------------------------------
 * 3) stack_trace_save_tsk()/stack_trace_print(): present in 5.15 kernel/stacktrace.c but not
 *    imported by any phone module, so no CRC. Only the CONFIG_ARCH_STACKWALK body of
 *    qdf_print_thread_trace() uses them, and that is pure diagnostics (thread watchdog /
 *    timeout dumps). Keep the call graph honest: print the current task's stack with
 *    dump_stack() when it is the task being asked about, otherwise report "no entries".
 * ------------------------------------------------------------------------------------------- */
static inline unsigned int
s23_compat_stack_trace_save_tsk(struct task_struct *tsk, unsigned long *store,
				unsigned int size, unsigned int skip)
{
	if (tsk == current)
		dump_stack();

	return 0;
}

static inline void
s23_compat_stack_trace_print(const unsigned long *entries, unsigned int nr_entries,
			     int spaces)
{
	/* nothing saved, so nothing to print; dump_stack() already emitted the trace */
}

/* ---------------------------------------------------------------------------------------------
 * 4) regulatory_set_wiphy_regd_sync(): NOT replaced. 5.15 net/wireless/reg.c:4118 exports exactly
 *    this function (same name, same two pointer arguments), and the phone's own cfg80211.ko
 *    publishes its CRC (0xb7f3691c, see /work/symvers/s911/extra-exports.symvers), so the S24
 *    call site keeps calling the kernel API directly. It is listed here only so the eight-symbol
 *    audit in docs/inbound/kernel-compat.md stays one list.
 * ------------------------------------------------------------------------------------------- */

/* ---------------------------------------------------------------------------------------------
 * 5) cfg80211_tid_to_link_map_change(): 6.1+/11be-MLO only (the S23 firmware and the qca6490
 *    profile have no MLO). Build-only stub: the T2LM notification never reaches cfg80211,
 *    hdd_tid_to_link_map() still reports success for the internal bookkeeping.
 * ------------------------------------------------------------------------------------------- */
struct net_device;

static inline int
s23_compat_cfg80211_tid_to_link_map_change(struct net_device *dev, void *map)
{
	return -EOPNOTSUPP;
}

#endif /* S23_KAPI_COMPAT_H */
