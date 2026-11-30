<template>
  <!-- the end of a special trip (plan 014): the job, its pay and what took from it -->
  <div class="sp-res">
    <b>{{ t("sp.res." + sp.kind) }}</b>
    <span v-if="sp.kind === 'charter' && sp.from">{{ sp.from }} → {{ sp.to }}</span>
    <span v-if="sp.kind === 'school' && sp.school">{{ sp.school }}</span>
    <span class="earned">{{ t("sp.res.pay", { n: sp.pay }) }}</span>
    <span v-if="sp.latePct > 0" class="cut">{{ t("sp.res.late", { n: sp.lateMin, p: sp.latePct }) }}</span>
    <span v-if="sp.comfortPct > 0" class="cut">{{ t("sp.res.rough", { p: sp.comfortPct }) }}</span>
    <span v-if="sp.kind === 'tour' && sp.sights" class="muted">{{ t("sp.res.told", { n: sp.told || 0, of: sp.sights }) }}</span>
    <span v-if="sp.wiki" class="muted small">{{ t("sp.res.wiki") }}</span>
  </div>
</template>

<script setup>
import { t } from "./i18n.js"
defineProps({ sp: { type: Object, required: true } })
</script>

<style scoped lang="scss">
.sp-res { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 14px; padding: 10px 12px; border-radius: 10px; background: var(--panel-3);
  .earned { font-weight: 800; color: var(--ok, #6c6); } .cut { color: var(--late); } .small { font-size: 12px; } }
</style>
