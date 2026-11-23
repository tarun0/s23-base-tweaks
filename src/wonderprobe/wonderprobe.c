#include <linux/module.h>
#include <linux/kernel.h>

extern const void *qca_s23_wonder_priv;

struct wt_priv_probe {
	int ver;
	const void *ops;
};

static int __init wonderprobe_init(void)
{
	const void *p = qca_s23_wonder_priv;

	pr_info("wonderprobe: qca_s23_wonder_priv=%px\n", p);
	if (p) {
		const struct wt_priv_probe *w = p;

		pr_info("wonderprobe: ver=%d ops=%px\n", w->ver, w->ops);
	}
	return 0;
}

static void __exit wonderprobe_exit(void)
{
	pr_info("wonderprobe: unloaded\n");
}

module_init(wonderprobe_init);
module_exit(wonderprobe_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Read qca_s23_wonder_priv for the inbound port");
