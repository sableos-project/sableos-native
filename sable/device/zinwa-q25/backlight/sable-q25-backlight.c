// SPDX-License-Identifier: GPL-2.0-only
/*
 * SableOS: dims the Zinwa Q25 with the display PWM.
 *
 * Marathon's panel driver sets brightness by moving the panel's bias, which
 * the OCP2131 supplies. The Q25s without that chip have a fixed bias (see
 * image/mt8781-zinwa-q25.dtb), so their backlight is always at its brightest
 * and black glows. On them GPIO 84 is the backlight itself, dimmed by the
 * display PWM, as in the phone's stock brightness dtbo and in SableOS 2.0 for
 * Android (zinwaq25-sableos, kernel patch 0906).
 *
 * This takes over the panel driver's own backlight device, so that its order
 * on and off, its name and its users stay as they are. Unloading the module
 * puts all of it back.
 */

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/backlight.h>
#include <linux/bitfield.h>
#include <linux/clk.h>
#include <linux/clk-provider.h>
#include <linux/io.h>
#include <linux/math64.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/workqueue.h>

/* The display PWM, laid out as the MT8183's (drivers/pwm/pwm-mtk-disp.c). */
#define PWM_EN			0x00
#define PWM_CON0		0x18
#define PWM_CON0_CLKDIV		GENMASK(26, 16)
#define PWM_CON1		0x1c
#define PWM_CON1_PERIOD		GENMASK(11, 0)
#define PWM_CON1_HIGH		GENMASK(28, 16)
#define PWM_DEBUG		0x80
#define PWM_DEBUG_DIRECT	GENMASK(1, 0)

/* GPIO 84's function: 0 is a plain GPIO, 1 the display PWM. */
#define PIN_MODE		0x3a0
#define PIN_MODE_MASK		GENMASK(18, 16)
#define PIN_MODE_PWM		BIT(16)

#define CLOCK_HZ		26000000UL

#define LEVEL_MAX		2047
#define BIAS_DEFAULT		14	/* 5.4 V, which the fixed supplies give */
#define ATTACH_TRIES		120
#define ATTACH_EVERY		msecs_to_jiffies(500)

static char *panel = "14013000.dsi.0";
module_param(panel, charp, 0444);
MODULE_PARM_DESC(panel, "Name of the panel's backlight device");

static unsigned int period_ns = 393850;
module_param(period_ns, uint, 0444);
MODULE_PARM_DESC(period_ns, "PWM period, the stock brightness dtbo's by default");

static struct {
	void __iomem *pwm;
	void __iomem *pio;
	struct clk *clk_main;
	struct clk *clk_mm;
	struct backlight_device *bl;
	const struct backlight_ops *panel_ops;
	struct backlight_ops ops;
	int panel_max;
	int panel_level;
	u32 pin_mode;
	bool lit;
	int tries;
} q25;

static void update(void __iomem *reg, u32 mask, u32 value)
{
	writel((readl(reg) & ~mask) | value, reg);
}

/*
 * The share of the period the light is on, out of LEVEL_MAX. The eye sees
 * light by its ratio, so it follows the cube of the level. A 25th of the light
 * always stays, so that no setting looks like a screen that is off: the
 * shell's lowest, 28% of the levels, gives 6% of the light, and half 16%.
 */
static u32 duty(u32 level)
{
	u32 least = LEVEL_MAX / 25;
	u64 cube = (u64)level * level * level;

	return least + div_u64(cube * (LEVEL_MAX - least),
			       LEVEL_MAX * LEVEL_MAX) / LEVEL_MAX;
}

static int pwm_on(int level)
{
	u32 div, period, high;
	u64 cycles;
	int ret;

	if (!q25.lit) {
		ret = clk_prepare_enable(q25.clk_main);
		if (ret)
			return ret;
		ret = clk_prepare_enable(q25.clk_mm);
		if (ret) {
			clk_disable_unprepare(q25.clk_main);
			return ret;
		}
		q25.lit = true;
		/* Rare, as the screen turns on, and all there is to go by when it stays dark. */
		pr_info("light on, level %d\n", level);
	}

	cycles = div_u64((u64)clk_get_rate(q25.clk_main) * period_ns, NSEC_PER_SEC);
	div = min_t(u64, cycles >> 12, FIELD_MAX(PWM_CON0_CLKDIV));
	period = min_t(u32, div_u64(cycles, div + 1), FIELD_MAX(PWM_CON1_PERIOD) + 1);
	high = clamp_t(u32, DIV_ROUND_CLOSEST(period * duty(level), LEVEL_MAX), 1, period);

	update(q25.pwm + PWM_DEBUG, PWM_DEBUG_DIRECT, PWM_DEBUG_DIRECT);
	update(q25.pwm + PWM_CON0, PWM_CON0_CLKDIV, FIELD_PREP(PWM_CON0_CLKDIV, div));
	update(q25.pwm + PWM_CON1, PWM_CON1_PERIOD | PWM_CON1_HIGH,
	       FIELD_PREP(PWM_CON1_PERIOD, period - 1) | FIELD_PREP(PWM_CON1_HIGH, high));
	update(q25.pwm + PWM_EN, BIT(0), BIT(0));
	return 0;
}

static void pwm_off(void)
{
	if (!q25.lit)
		return;
	update(q25.pwm + PWM_EN, BIT(0), 0);
	clk_disable_unprepare(q25.clk_mm);
	clk_disable_unprepare(q25.clk_main);
	q25.lit = false;
	pr_info("light off\n");
}

/* The panel driver turns the display itself on and off; its bias stays put. */
static int panel_update(struct backlight_device *bl)
{
	int level = bl->props.brightness;
	int ret;

	bl->props.brightness = BIAS_DEFAULT;
	ret = q25.panel_ops->update_status(bl);
	bl->props.brightness = level;
	return ret;
}

/* Called with the backlight's ops_lock held. */
static int q25_update_status(struct backlight_device *bl)
{
	int level = backlight_get_brightness(bl);
	int ret;

	if (backlight_is_blank(bl) || level == 0) {
		pwm_off();
		return panel_update(bl);
	}

	ret = panel_update(bl);
	if (ret)
		return ret;
	return pwm_on(level);
}

static void set_pin_mode(u32 mode)
{
	update(q25.pio + PIN_MODE, PIN_MODE_MASK, mode);
}

/* Gives the panel driver its backlight back; ops_lock is held. */
static void restore_locked(void)
{
	q25.bl->ops = q25.panel_ops;
	q25.bl->props.max_brightness = q25.panel_max;
	q25.bl->props.brightness = min(q25.panel_level, q25.panel_max);
}

static void attach(struct work_struct *work);
static DECLARE_DELAYED_WORK(attach_work, attach);

static void attach(struct work_struct *work)
{
	struct backlight_device *bl = backlight_device_get_by_name(panel);
	int ret;

	if (!bl) {
		if (++q25.tries < ATTACH_TRIES)
			schedule_delayed_work(&attach_work, ATTACH_EVERY);
		else
			pr_err("no backlight named %s; left as it was\n", panel);
		return;
	}

	mutex_lock(&bl->ops_lock);
	if (!bl->ops) {
		mutex_unlock(&bl->ops_lock);
		put_device(&bl->dev);
		return;
	}
	q25.bl = bl;
	q25.panel_ops = bl->ops;
	q25.panel_max = bl->props.max_brightness;
	q25.panel_level = bl->props.brightness;
	q25.ops = *bl->ops;
	q25.ops.update_status = q25_update_status;
	q25.pin_mode = readl(q25.pio + PIN_MODE) & PIN_MODE_MASK;

	bl->props.max_brightness = LEVEL_MAX;
	bl->props.brightness = DIV_ROUND_CLOSEST(q25.panel_level * LEVEL_MAX, q25.panel_max);
	bl->ops = &q25.ops;

	/* The PWM runs before the pin follows it, so a lit screen stays lit. */
	ret = q25_update_status(bl);
	if (ret) {
		pr_err("the PWM did not start (%d); left as it was\n", ret);
		pwm_off();
		restore_locked();
	} else {
		set_pin_mode(PIN_MODE_PWM);
		pr_info("the display PWM dims %s, 0 to %d\n", panel, LEVEL_MAX);
	}
	mutex_unlock(&bl->ops_lock);
	if (ret) {
		put_device(&bl->dev);
		q25.bl = NULL;
	}
}

/*
 * The bootloader leaves the PWM on the SoC's low-power oscillator, which this
 * kernel does not describe: its rate reads 0, and a period of 0 cycles is a
 * light that never comes on. The first parent is the 26 MHz crystal. Not by
 * clk_set_rate(), which asks every parent and crashes in the oscillator's
 * dividers, as those have no parent themselves.
 */
static int use_crystal(struct clk *mux, struct clk *out)
{
	struct clk_hw *hw = clk_hw_get_parent_by_index(__clk_get_hw(mux), 0);
	struct clk *crystal;
	int ret;

	if (!hw || clk_hw_get_rate(hw) != CLOCK_HZ)
		return -ENODEV;

	crystal = clk_hw_get_clk(hw, KBUILD_MODNAME);
	if (IS_ERR(crystal))
		return PTR_ERR(crystal);
	ret = clk_set_parent(mux, crystal);
	clk_put(crystal);
	if (ret)
		return ret;

	return clk_get_rate(out) == CLOCK_HZ ? 0 : -EINVAL;
}

static int __init q25_backlight_init(void)
{
	struct device_node *np;
	int ret = -ENODEV;

	if (!of_machine_is_compatible("zinwa,q25"))
		return -ENODEV;

	np = of_find_compatible_node(NULL, NULL, "mediatek,mt6789-pinctrl");
	if (!np)
		return -ENODEV;
	q25.pio = of_iomap(np, 0);
	of_node_put(np);
	if (!q25.pio)
		return -ENOMEM;

	np = of_find_compatible_node(NULL, NULL, "mediatek,mt6789-disp-pwm");
	if (!np)
		goto err_pio;
	q25.pwm = of_iomap(np, 0);
	if (!q25.pwm) {
		ret = -ENOMEM;
		goto err_node;
	}
	q25.clk_main = of_clk_get_by_name(np, "main");
	if (IS_ERR(q25.clk_main)) {
		ret = PTR_ERR(q25.clk_main);
		goto err_pwm;
	}
	q25.clk_mm = of_clk_get_by_name(np, "mm");
	if (IS_ERR(q25.clk_mm)) {
		ret = PTR_ERR(q25.clk_mm);
		goto err_clk;
	}
	of_node_put(np);

	ret = use_crystal(q25.clk_mm, q25.clk_main);
	if (ret) {
		pr_err("the PWM's clock runs at %lu Hz (%d); left as it was\n",
		       clk_get_rate(q25.clk_main), ret);
		goto err_clk_mm;
	}

	schedule_delayed_work(&attach_work, 0);
	return 0;

err_clk:
	clk_put(q25.clk_main);
err_pwm:
	iounmap(q25.pwm);
err_node:
	of_node_put(np);
	goto err_pio;
err_clk_mm:
	clk_put(q25.clk_mm);
	clk_put(q25.clk_main);
	iounmap(q25.pwm);
err_pio:
	iounmap(q25.pio);
	return ret;
}
module_init(q25_backlight_init);

static void __exit q25_backlight_exit(void)
{
	cancel_delayed_work_sync(&attach_work);
	if (q25.bl) {
		mutex_lock(&q25.bl->ops_lock);
		if (q25.bl->ops == &q25.ops) {
			set_pin_mode(q25.pin_mode);
			pwm_off();
			restore_locked();
			q25.bl->ops->update_status(q25.bl);
		}
		mutex_unlock(&q25.bl->ops_lock);
		put_device(&q25.bl->dev);
	}
	clk_put(q25.clk_mm);
	clk_put(q25.clk_main);
	iounmap(q25.pwm);
	iounmap(q25.pio);
}
module_exit(q25_backlight_exit);

MODULE_DESCRIPTION("PWM brightness for the Zinwa Q25");
MODULE_LICENSE("GPL");
MODULE_SOFTDEP("pre: panel-zinwa-q20-hd720");
