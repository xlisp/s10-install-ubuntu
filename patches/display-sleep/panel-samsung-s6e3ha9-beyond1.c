// SPDX-License-Identifier: GPL-2.0
/*
 * Samsung S6E3HA9 "beyond1 A3 S0" panel of the Galaxy S10 (1440x3040 QHD+
 * Dynamic AMOLED, MIPI DSI command mode, 4 lanes, 2-slice 720x40 DSC).
 *
 * The bootloader lights the panel, DECON0 dual-DSC encoders, and the DSI link,
 * so this driver takes the panel over lit: off is DISPLAY_OFF + SLEEP_IN, on
 * re-sends DSC Compression Mode + 1440x3040 PPS + SLEEP_OUT + init registers +
 * AOR brightness + DISPLAY_ON. Reset and supplies are never touched.
 *
 * Sequences and bytes are from Samsung vendor kernel
 * panel/s6e3ha9/s6e3ha9_beyond1_a3_s0_panel.h and dimming.h.
 */

#include <linux/backlight.h>
#include <linux/cleanup.h>
#include <linux/delay.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>

#include <video/mipi_display.h>

#include <drm/display/drm_dsc.h>
#include <drm/drm_mipi_dsi.h>
#include <drm/drm_modes.h>
#include <drm/drm_panel.h>
#include <drm/drm_probe_helper.h>

#include "../tiny/exynos9820-decon.h"

/* S6E3HA9 beyond1 AOR range (vtotal = 3064 = 0xbf8; dimming.h: 0x0bc9..0x0014) */
#define AOR_DIMMEST	0x0bc9
#define AOR_BRIGHTEST	0x0014
#define MAX_BRIGHTNESS	255

struct beyond1_panel {
	struct drm_panel panel;
	struct mipi_dsi_device *dsi;
	struct backlight_device *bl;
	struct mutex lock;
	bool asleep;
	bool display_on;
};

static inline struct beyond1_panel *to_beyond1(struct drm_panel *panel)
{
	return container_of(panel, struct beyond1_panel, panel);
}

#define key1_on(ctx)	mipi_dsi_dcs_write_seq_multi(ctx, 0x9f, 0xa5, 0xa5)
#define key1_off(ctx)	mipi_dsi_dcs_write_seq_multi(ctx, 0x9f, 0x5a, 0x5a)
#define key2_on(ctx)	mipi_dsi_dcs_write_seq_multi(ctx, 0xf0, 0x5a, 0x5a)
#define key2_off(ctx)	mipi_dsi_dcs_write_seq_multi(ctx, 0xf0, 0xa5, 0xa5)
#define key3_on(ctx)	mipi_dsi_dcs_write_seq_multi(ctx, 0xfc, 0x5a, 0x5a)
#define key3_off(ctx)	mipi_dsi_dcs_write_seq_multi(ctx, 0xfc, 0xa5, 0xa5)

/* Exact 128-byte DSC PPS for Galaxy S10 1440x3040 (2 slices, 720x40, 8 bpp) */
static const u8 beyond1_pps_raw[128] = {
	0x11, 0x00, 0x00, 0x89, 0x30, 0x80, 0x0b, 0xe0,
	0x05, 0xa0, 0x00, 0x28, 0x02, 0xd0, 0x02, 0xd0,
	0x02, 0x00, 0x02, 0x68, 0x00, 0x20, 0x04, 0x6c,
	0x00, 0x0a, 0x00, 0x0c, 0x02, 0x77, 0x01, 0xe9,
	0x18, 0x00, 0x10, 0xf0, 0x03, 0x0c, 0x20, 0x00,
	0x06, 0x0b, 0x0b, 0x33, 0x0e, 0x1c, 0x2a, 0x38,
	0x46, 0x54, 0x62, 0x69, 0x70, 0x77, 0x79, 0x7b,
	0x7d, 0x7e, 0x01, 0x02, 0x01, 0x00, 0x09, 0x40,
	0x09, 0xbe, 0x19, 0xfc, 0x19, 0xfa, 0x19, 0xf8,
	0x1a, 0x38, 0x1a, 0x78, 0x1a, 0xb6, 0x2a, 0xf6,
	0x2b, 0x34, 0x2b, 0x74, 0x3b, 0x74, 0x6b, 0xf4,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
};

static void beyond1_close_keys(struct mipi_dsi_device *dsi, const char *why, int err)
{
	struct mipi_dsi_multi_context ctx = { .dsi = dsi };

	key3_off(&ctx);
	key2_off(&ctx);
	key1_off(&ctx);
	dev_warn(&dsi->dev, "%s failed (%d): keys closed (%d)\n", why, err, ctx.accum_err);
}

static void beyond1_set_aor(struct mipi_dsi_multi_context *ctx, int level)
{
	u32 aor = AOR_DIMMEST - (AOR_DIMMEST - AOR_BRIGHTEST) * level /
		  MAX_BRIGHTNESS;
	u8 b1[] = { 0xb1, aor >> 8, aor & 0xff };

	key2_on(ctx);
	mipi_dsi_dcs_write_buffer_multi(ctx, b1, sizeof(b1));
	mipi_dsi_dcs_write_seq_multi(ctx, 0xf7, 0x03);
	key2_off(ctx);
}

/* Samsung beyond1_a3_s0_init_cmdtbl without reset/supplies (1440x3040 DSC) */
static void beyond1_init_seq(struct beyond1_panel *bp, struct mipi_dsi_multi_context *ctx)
{
	struct drm_dsc_picture_parameter_set pps;

	BUILD_BUG_ON(sizeof(pps) != sizeof(beyond1_pps_raw));
	memcpy(&pps, beyond1_pps_raw, sizeof(pps));

	exynos9820_decon_link_dirty(bp->dsi->host, true);
	exynos9820_decon_hold_frames(bp->dsi->host, true);

	mipi_dsi_msleep(ctx, 5);
	key1_on(ctx);
	mipi_dsi_compression_mode_multi(ctx, true);
	mipi_dsi_picture_parameter_set_multi(ctx, &pps);
	key1_off(ctx);

	mipi_dsi_dcs_exit_sleep_mode_multi(ctx);
	mipi_dsi_msleep(ctx, 20);

	/* Scaler off (native 1440x3040) */
	key2_on(ctx);
	mipi_dsi_dcs_write_seq_multi(ctx, 0xba, 0x01, 0x26, 0x08, 0x08, 0xf3);
	key2_off(ctx);

	/* CASET 0..1439, PASET 0..3039 */
	mipi_dsi_dcs_write_seq_multi(ctx, MIPI_DCS_SET_COLUMN_ADDRESS, 0x00, 0x00, 0x05, 0x9f);
	mipi_dsi_dcs_write_seq_multi(ctx, MIPI_DCS_SET_PAGE_ADDRESS, 0x00, 0x00, 0x0b, 0xdf);

	key1_on(ctx);
	mipi_dsi_dcs_write_seq_multi(ctx, 0x1a, 0x1f, 0x00, 0x00, 0x00, 0x00);
	mipi_dsi_dcs_set_tear_on_multi(ctx, MIPI_DSI_DCS_TEAR_MODE_VBLANK);
	key1_off(ctx);

	key2_on(ctx);
	mipi_dsi_dcs_write_seq_multi(ctx, 0xed, 0x04, 0x4c);			/* ERR_FG */
	key3_on(ctx);
	mipi_dsi_dcs_write_seq_multi(ctx, 0xc5, 0x0d, 0x10, 0xb4, 0x3e, 0x01);	/* FFC 898 Mbps */
	key3_off(ctx);
	mipi_dsi_dcs_write_seq_multi(ctx, 0xb9, 0x01, 0xb0, 0xe1, 0x09, 0x00,
				     0x00, 0x00, 0x11, 0x03);			/* TSP_HSYNC */
	mipi_dsi_dcs_write_seq_multi(ctx, 0xb0, 0x04);
	mipi_dsi_dcs_write_seq_multi(ctx, 0xf6, 0x43);				/* ISC */
	mipi_dsi_dcs_write_seq_multi(ctx, 0x86, 0x01, 0x08, 0x10, 0x21, 0x11,
				     0x42, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00,
				     0x00, 0x00, 0x00);				/* STM_ENABLE */
	mipi_dsi_dcs_write_seq_multi(ctx, 0xb0, 0x95);
	mipi_dsi_dcs_write_seq_multi(ctx, 0xb1, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00); /* GAMMA_MODE1 */
	key2_off(ctx);

	beyond1_set_aor(ctx, backlight_get_brightness(bp->bl));

	if (ctx->accum_err)
		beyond1_close_keys(bp->dsi, "init_seq", ctx->accum_err);
	exynos9820_decon_hold_frames(bp->dsi->host, false);
}

static int beyond1_prepare(struct drm_panel *panel)
{
	struct beyond1_panel *bp = to_beyond1(panel);
	struct mipi_dsi_multi_context ctx = { .dsi = bp->dsi };

	guard(mutex)(&bp->lock);
	if (!bp->asleep)
		return 0;

	beyond1_init_seq(bp, &ctx);
	if (!ctx.accum_err)
		bp->asleep = false;
	return ctx.accum_err;
}

static int beyond1_enable(struct drm_panel *panel)
{
	struct beyond1_panel *bp = to_beyond1(panel);
	struct mipi_dsi_multi_context ctx = { .dsi = bp->dsi };

	guard(mutex)(&bp->lock);
	if (bp->display_on)
		return 0;

	mipi_dsi_msleep(&ctx, 34);
	key1_on(&ctx);
	mipi_dsi_dcs_set_display_on_multi(&ctx);
	key1_off(&ctx);

	if (!ctx.accum_err)
		bp->display_on = true;
	else
		beyond1_close_keys(bp->dsi, "enable", ctx.accum_err);
	return ctx.accum_err;
}

static int beyond1_disable(struct drm_panel *panel)
{
	struct beyond1_panel *bp = to_beyond1(panel);
	struct mipi_dsi_multi_context ctx = { .dsi = bp->dsi };

	guard(mutex)(&bp->lock);
	key1_on(&ctx);
	mipi_dsi_dcs_set_display_off_multi(&ctx);
	key1_off(&ctx);
	bp->display_on = false;
	if (ctx.accum_err)
		beyond1_close_keys(bp->dsi, "disable", ctx.accum_err);
	return ctx.accum_err;
}

static int beyond1_unprepare(struct drm_panel *panel)
{
	struct beyond1_panel *bp = to_beyond1(panel);
	struct mipi_dsi_multi_context ctx = { .dsi = bp->dsi };

	guard(mutex)(&bp->lock);
	key1_on(&ctx);
	mipi_dsi_dcs_enter_sleep_mode_multi(&ctx);
	key1_off(&ctx);
	mipi_dsi_msleep(&ctx, 120);
	bp->asleep = true;
	if (ctx.accum_err)
		beyond1_close_keys(bp->dsi, "unprepare", ctx.accum_err);
	return ctx.accum_err;
}

static const struct drm_display_mode beyond1_mode = {
	/* command mode 1440x3040@60Hz; porches from S10 stock DTBO s6e3ha9_ddi */
	.clock = 1446 * 3064 * 60 / 1000,
	.hdisplay = 1440,
	.hsync_start = 1440 + 2,
	.hsync_end = 1440 + 2 + 2,
	.htotal = 1440 + 2 + 2 + 2,
	.vdisplay = 3040,
	.vsync_start = 3040 + 8,
	.vsync_end = 3040 + 8 + 1,
	.vtotal = 3040 + 8 + 1 + 15,
	.width_mm = 69,
	.height_mm = 142,
	.type = DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED,
};

static int beyond1_get_modes(struct drm_panel *panel,
			     struct drm_connector *connector)
{
	return drm_connector_helper_get_modes_fixed(connector, &beyond1_mode);
}

static const struct drm_panel_funcs beyond1_panel_funcs = {
	.prepare = beyond1_prepare,
	.enable = beyond1_enable,
	.disable = beyond1_disable,
	.unprepare = beyond1_unprepare,
	.get_modes = beyond1_get_modes,
};

static int beyond1_bl_update_status(struct backlight_device *bl)
{
	struct beyond1_panel *bp = bl_get_data(bl);
	struct mipi_dsi_multi_context ctx = { .dsi = bp->dsi };

	guard(mutex)(&bp->lock);
	if (bp->asleep)
		return 0;

	beyond1_set_aor(&ctx, backlight_get_brightness(bl));
	if (ctx.accum_err)
		beyond1_close_keys(bp->dsi, "backlight", ctx.accum_err);
	return ctx.accum_err;
}

static const struct backlight_ops beyond1_bl_ops = {
	.update_status = beyond1_bl_update_status,
};

static int beyond1_recover(void *priv, unsigned int level)
{
	struct beyond1_panel *bp = priv;
	struct mipi_dsi_multi_context ctx = { .dsi = bp->dsi };

	guard(mutex)(&bp->lock);
	if (bp->asleep)
		return -EBUSY;
	switch (level) {
	case 0:
		key1_on(&ctx);
		mipi_dsi_dcs_set_tear_off_multi(&ctx);
		key1_off(&ctx);
		break;
	case 1:
		key1_on(&ctx);
		mipi_dsi_dcs_set_tear_on_multi(&ctx, MIPI_DSI_DCS_TEAR_MODE_VBLANK);
		key1_off(&ctx);
		break;
	default:
		key1_on(&ctx);
		mipi_dsi_dcs_enter_sleep_mode_multi(&ctx);
		key1_off(&ctx);
		mipi_dsi_msleep(&ctx, 120);
		beyond1_init_seq(bp, &ctx);
		mipi_dsi_msleep(&ctx, 34);
		key1_on(&ctx);
		mipi_dsi_dcs_set_display_on_multi(&ctx);
		key1_off(&ctx);
		break;
	}
	if (ctx.accum_err)
		beyond1_close_keys(bp->dsi, "recover", ctx.accum_err);
	dev_info(&bp->dsi->dev, "recover %u: %d\n", level, ctx.accum_err);
	return ctx.accum_err;
}

static int beyond1_probe(struct mipi_dsi_device *dsi)
{
	struct backlight_properties props = {
		.type = BACKLIGHT_RAW,
		.brightness = 180,
		.max_brightness = MAX_BRIGHTNESS,
		.scale = BACKLIGHT_SCALE_LINEAR,
	};
	struct device *dev = &dsi->dev;
	struct beyond1_panel *bp;
	int ret;

	bp = devm_drm_panel_alloc(dev, struct beyond1_panel, panel,
				  &beyond1_panel_funcs, DRM_MODE_CONNECTOR_DSI);
	if (IS_ERR(bp))
		return PTR_ERR(bp);

	bp->dsi = dsi;
	bp->display_on = true;
	ret = devm_mutex_init(dev, &bp->lock);
	if (ret)
		return ret;
	mipi_dsi_set_drvdata(dsi, bp);

	dsi->lanes = 4;
	dsi->format = MIPI_DSI_FMT_RGB888;
	dsi->mode_flags = MIPI_DSI_CLOCK_NON_CONTINUOUS;

	bp->bl = devm_backlight_device_register(dev, dev_name(dev), dev, bp,
						&beyond1_bl_ops, &props);
	if (IS_ERR(bp->bl))
		return dev_err_probe(dev, PTR_ERR(bp->bl),
				     "failed to register backlight\n");
	bp->panel.backlight = bp->bl;

	drm_panel_add(&bp->panel);

	ret = mipi_dsi_attach(dsi);
	if (ret) {
		drm_panel_remove(&bp->panel);
		return dev_err_probe(dev, ret, "failed to attach to DSI host\n");
	}

	backlight_update_status(bp->bl);
	exynos9820_decon_set_recover(dsi->host, beyond1_recover, bp);
	dev_info(dev, "S6E3HA9 1440x3040 DSC panel attached\n");
	return 0;
}

static void beyond1_remove(struct mipi_dsi_device *dsi)
{
	struct beyond1_panel *bp = mipi_dsi_get_drvdata(dsi);

	exynos9820_decon_set_recover(dsi->host, NULL, NULL);
	mipi_dsi_detach(dsi);
	drm_panel_remove(&bp->panel);
}

static const struct of_device_id beyond1_of_match[] = {
	{ .compatible = "samsung,s6e3ha9-beyond1" },
	{ }
};
MODULE_DEVICE_TABLE(of, beyond1_of_match);

static struct mipi_dsi_driver beyond1_driver = {
	.probe = beyond1_probe,
	.remove = beyond1_remove,
	.driver = {
		.name = "panel-samsung-s6e3ha9-beyond1",
		.of_match_table = beyond1_of_match,
	},
};
module_mipi_dsi_driver(beyond1_driver);

MODULE_DESCRIPTION("Samsung S6E3HA9 1440x3040 DSC panel of the Galaxy S10 (bootloader handover)");
MODULE_LICENSE("GPL");
