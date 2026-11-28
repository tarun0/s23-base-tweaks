// SPDX-License-Identifier: GPL-2.0
/*
 * wifikick: restart a Wi-Fi firmware recovery that cnss2 left stuck.
 *
 * After a firmware crash cnss2 sets CNSS_DRIVER_RECOVERY and runs shutdown -> dump -> power-up. If the
 * firmware does not come back, nothing clears that bit, every later recovery is refused ("Recovery is
 * already in progress") and the host driver stays locked in its recovery transition: Wi-Fi and hotspot
 * are dead until reboot. This module, loaded once, checks for exactly that state, clears the bit and asks
 * cnss2 for a fresh recovery through its exported cnss_schedule_recovery().
 *
 * Parameters:
 *   expect=<driver_state>  required; the value debugfs cnss/stats shows. Refuses on any mismatch, so a
 *                          state that changed between check and load is never touched.
 *   dry=1 (default)        only check and log. dry=0 acts.
 * The module does its work in init and stays loaded doing nothing; rmmod it afterwards.
 */
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/pci.h>
#include <linux/kallsyms.h>
#include <linux/delay.h>
#include "main.h"	/* cnss2 private: struct cnss_plat_data, enum cnss_driver_state */
#include "pci.h"	/* cnss2 private: struct cnss_pci_data */
#include <net/cfg80211.h>
#include "core.h"	/* net/wireless private: struct cfg80211_registered_device */

#define CNSS_PDEV "b0000000.qcom,cnss-qca6490"

static unsigned long expect;
module_param(expect, ulong, 0444);
static int dry = 1;
module_param(dry, int, 0444);
/*
 * mode=0: restart the recovery (firmware down, recovery flag stuck), wait for the firmware, then do the
 *         host reinit of mode=1 (only if our own recovery is the one that ran).
 * mode=1: (manual) the firmware is back but cnss2 skipped the host re-init (it does so when the recovery started
 *         with the firmware down: CNSS_FW_BOOT_RECOVERY clears the recovery flag before the driver probe
 *         call), so the host driver is still locked in its SSR transition. Call its reinit, as cnss2's
 *         cnss_pci_call_driver_probe() would have.
 * mode=2: the driver unload is waiting in cfg80211's wiphy_unregister() for rdev->opencount to reach 0,
 *         but every interface of the wiphy is already gone; the count leaked (seen: -2, after an AirDrop
 *         session: more decrements than increments, so it can never reach 0).
 *         With the wdev list empty, set the count to 0 and wake the waiter.
 */
static int mode;
module_param(mode, int, 0444);

static int is_phy(struct device *dev, void *data)
{
	return dev->class && !strcmp(dev->class->name, "ieee80211");
}

static int wiphy_unleak(struct pci_dev *pci)
{
	struct device *d = device_find_child(&pci->dev, NULL, is_phy);
	struct cfg80211_registered_device *rdev;
	int ret = 0, cnt, empty;

	if (!d) {
		pr_err("wifikick: no wiphy under the qca6490 PCI device\n");
		return -ENODEV;
	}
	rdev = wiphy_to_rdev(container_of(d, struct wiphy, dev));
	wiphy_lock(&rdev->wiphy);
	cnt = rdev->opencount;
	empty = list_empty(&rdev->wiphy.wdev_list);
	pr_info("wifikick: %s registered=%d opencount=%d wdev_list %s\n", dev_name(d),
		rdev->wiphy.registered, cnt, empty ? "empty" : "not empty");
	if (!empty || cnt == 0 || cnt > 16 || cnt < -16) {
		pr_err("wifikick: interfaces still present or count not a leak, refusing\n");
		ret = -EINVAL;
	} else if (dry) {
		pr_info("wifikick: dry run: would reset opencount %d -> 0\n", cnt);
	} else {
		rdev->opencount = 0;
		pr_info("wifikick: opencount %d -> 0\n", cnt);
	}
	wiphy_unlock(&rdev->wiphy);
	if (!ret && !dry)
		wake_up(&rdev->dev_wait);
	put_device(d);
	return ret;
}

/* addr must be the start of symbol name (or of its CFI jump-table entry name.cfi_jt) inside module mod */
static int sym_is(void *addr, const char *name, const char *mod)
{
	char buf[KSYM_SYMBOL_LEN];
	size_t n = strlen(name);

	sprint_symbol(buf, (unsigned long)addr);
	pr_info("wifikick: %px -> %s\n", addr, buf);
	if (strncmp(buf, name, n) || !strstr(buf, mod))
		return 0;
	return !strncmp(buf + n, "+0x0/", 5) || !strncmp(buf + n, ".cfi_jt+0x0/", 12);
}

static int host_reinit(struct cnss_plat_data *p, struct pci_dev *pci, unsigned long st)
{
	struct cnss_pci_data *pp = dev_get_drvdata(&pci->dev);
	struct cnss_wlan_driver *ops;
	int ret;

	if (!test_bit(CNSS_FW_READY, &st) || !test_bit(CNSS_QMI_WLFW_CONNECTED, &st) ||
	    !test_bit(CNSS_DRIVER_PROBED, &st) || test_bit(CNSS_DRIVER_RECOVERY, &st) ||
	    test_bit(CNSS_FW_BOOT_RECOVERY, &st) || test_bit(CNSS_DRIVER_UNLOADING, &st) ||
	    test_bit(CNSS_DRIVER_LOADING, &st) || test_bit(CNSS_DRIVER_IDLE_RESTART, &st) ||
	    test_bit(CNSS_DRIVER_IDLE_SHUTDOWN, &st) || test_bit(CNSS_IN_REBOOT, &st)) {
		pr_err("wifikick: not the firmware-up, host-not-reinitialised state, refusing\n");
		return -EINVAL;
	}
	if (!pp || pp->pci_dev != pci || pp->plat_priv != p) {
		pr_err("wifikick: cnss pci data not recognised, refusing\n");
		return -EINVAL;
	}
	ops = READ_ONCE(pp->driver_ops);
	/* the registered ops must be qca6490's own pld_pcie_ops, and its reinit inside qca6490 */
	if (!ops || !sym_is(ops, "pld_pcie_ops", "[qca6490]") ||
	    !ops->reinit || !sym_is(ops->reinit, "pld_pcie_reinit", "[qca6490]")) {
		pr_err("wifikick: host driver ops not recognised, refusing\n");
		return -EINVAL;
	}
	if (dry) {
		pr_info("wifikick: dry run: would call host reinit\n");
		return 0;
	}
	ret = ops->reinit(pci, pp->pci_device_id);
	pr_info("wifikick: host reinit returned %d\n", ret);
	return ret;
}

static int __init wifikick_init(void)
{
	struct device *d;
	struct cnss_plat_data *p;
	struct pci_dev *pci = NULL;
	unsigned long st;
	u32 c0, cnt;
	int ret = 0, i;

	d = bus_find_device_by_name(&platform_bus_type, NULL, CNSS_PDEV);
	if (!d) {
		pr_err("wifikick: %s not found\n", CNSS_PDEV);
		return -ENODEV;
	}
	p = dev_get_drvdata(d);
	if (!p || p->plat_dev != to_platform_device(d)) {
		pr_err("wifikick: cnss plat data not recognised, refusing\n");
		ret = -EINVAL;
		goto out;
	}
	st = READ_ONCE(p->driver_state);
	pr_info("wifikick: driver_state=0x%lx expect=0x%lx recovery_count=%u dry=%d\n",
		st, expect, p->recovery_count, dry);
	if (st != expect) {
		pr_err("wifikick: state differs from expect, refusing\n");
		ret = -EINVAL;
		goto out;
	}
	if (mode == 2 && !test_bit(CNSS_DRIVER_UNLOADING, &st)) {
		pr_err("wifikick: no driver unload in progress, refusing\n");
		ret = -EINVAL;
		goto out;
	}
	if (mode == 1 || mode == 2) {
		pci = pci_get_device(0x17cb, 0x1103, NULL);
		ret = !pci ? -ENODEV : mode == 1 ? host_reinit(p, pci, st) : wiphy_unleak(pci);
		goto out;
	}
	/* only the stuck pattern: recovery flagged, firmware not up, nothing else in flight */
	if (!test_bit(CNSS_DRIVER_RECOVERY, &st) || !test_bit(CNSS_DRIVER_PROBED, &st) ||
	    test_bit(CNSS_QMI_WLFW_CONNECTED, &st) || test_bit(CNSS_FW_READY, &st) ||
	    test_bit(CNSS_DRIVER_LOADING, &st) || test_bit(CNSS_DRIVER_UNLOADING, &st) ||
	    test_bit(CNSS_DRIVER_IDLE_RESTART, &st) || test_bit(CNSS_DRIVER_IDLE_SHUTDOWN, &st) ||
	    test_bit(CNSS_IN_COLD_BOOT_CAL, &st) || test_bit(CNSS_IN_REBOOT, &st) ||
	    test_bit(CNSS_IN_SUSPEND_RESUME, &st)) {
		pr_err("wifikick: not the stuck-recovery state, refusing\n");
		ret = -EINVAL;
		goto out;
	}
	pci = pci_get_device(0x17cb, 0x1103, NULL);	/* qca6490 */
	if (!pci) {
		pr_err("wifikick: qca6490 PCI device not found\n");
		ret = -ENODEV;
		goto out;
	}
	if (dry) {
		pr_info("wifikick: dry run: state matches, would restart recovery\n");
		goto out;
	}
	c0 = READ_ONCE(p->recovery_count);
	clear_bit(CNSS_DRIVER_RECOVERY, &p->driver_state);
	cnss_schedule_recovery(&pci->dev, CNSS_REASON_DEFAULT);
	pr_info("wifikick: recovery rescheduled\n");
	/*
	 * The firmware was down, so cnss2 runs this as a firmware-boot recovery and skips the host reinit
	 * (see mode=1). Wait for the firmware and do the reinit here, but only if exactly our recovery ran
	 * (recovery_count +1): a reinit without a pending host SSR transition is a QDF_BUG in the host.
	 */
	for (i = 0; i < 150; i++) {	/* 30 s */
		msleep(200);
		st = READ_ONCE(p->driver_state);
		cnt = READ_ONCE(p->recovery_count);
		if (cnt == c0)		/* the cnss event worker has not run our recovery yet */
			continue;
		if (cnt != c0 + 1) {
			pr_err("wifikick: another recovery ran (count %u, was %u), not re-initialising\n",
			       cnt, c0);
			ret = -EBUSY;
			goto out;
		}
		if (test_bit(CNSS_FW_READY, &st) && !test_bit(CNSS_DRIVER_RECOVERY, &st))
			break;
	}
	if (i == 150) {
		pr_err("wifikick: firmware did not come back (state 0x%lx, count %u)\n", st,
		       p->recovery_count);
		ret = -ETIMEDOUT;
		goto out;
	}
	/* let cnss2's fw_ready handler finish (driver probe call, time sync) before reinit */
	msleep(1000);
	st = READ_ONCE(p->driver_state);
	if (READ_ONCE(p->recovery_count) != c0 + 1) {
		pr_err("wifikick: another recovery started, not re-initialising\n");
		ret = -EBUSY;
		goto out;
	}
	pr_info("wifikick: firmware back after %d ms (state 0x%lx)\n", (i + 1) * 200 + 1000, st);
	/*
	 * shortcut: no module reference is held on qca6490 around the reinit call (__module_address has
	 * no CRC on this phone). Nothing unloads qca6490 at runtime except a manual rmmod; rescue.sh
	 * runs one at a time. Upgrade if anything starts unloading it automatically.
	 */
	ret = host_reinit(p, pci, st);
out:
	pci_dev_put(pci);
	put_device(d);
	return ret;
}

static void __exit wifikick_exit(void)
{
}

module_init(wifikick_init);
module_exit(wifikick_exit);
MODULE_LICENSE("GPL v2");
MODULE_DESCRIPTION("Restart a stuck cnss2 Wi-Fi firmware recovery");
