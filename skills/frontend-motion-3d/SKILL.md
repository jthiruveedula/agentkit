---
name: frontend-motion-3d
description: Pick the lightest stack for UI animation and 3D (CSS, GSAP, three.js) within a perf budget. Use when asked for motion, scroll effects or WebGL.
triggers: [animation, animate, scroll animation, scroll effect, scroll effects, scrolltrigger, gsap, three js, threejs, 3d, webgl, r3f, parallax, motion design, reduced motion, hover effect]
on_demand: true
version: 0.1.0
allowed-tools: Read, Edit, Write, Grep
---

# Frontend Motion & 3D

Choose the lightest tool, set the budget, then build.

## Procedure

1. **Match the effect to the lightest tool** (`reference/stack.md` has the
   full table). Named skills other than `ext-*` are optional; if one is not
   installed, follow this file and `reference/stack.md` directly:
   - hover, enter/exit, layout shifts → CSS transitions or `motion-dev`
   - sequenced timelines, text splits, SVG morphs → `gsap-core`, `gsap-timeline`, `gsap-plugins`
   - scroll-driven storytelling, pinning, scrub → `gsap-scrolltrigger` (or CSS scroll-driven animations for simple cases)
   - a 3D scene, model viewer, shaders → three.js; in React, React Three Fiber + drei
   - immersive scroll-through 3D world → `scroll-world`; 3D data viz → `3dviz-pro-max`
   - rendered video / motion graphics from HTML → `hyperframes`
   - visual direction, layout, type, color → `ext-hallmark` first (every UI change passes its Floor + sloplint)
   - charts, graphs, KPI tiles, dashboards → `chart-design` (form, honest axes, palette check)
   - any public page or site → `ext-seo` baseline (meta, canonical, OG, JSON-LD, sitemap, robots)
   - how a live reference site builds an effect → `ext-rea`
     (`inspect_web_page`, `analyze_web_bundle`), then reimplement it. Never copy its code or assets.
   Detect what the project already uses (`package.json`) and stay with it.
   Never add a second animation library for an effect the first covers.

2. **Set the budget before code.** 60fps on a mid-range laptop; animate
   only `transform` and `opacity`; LCP element never waits on JS or a 3D
   scene; 3D bundle lazy-loaded below the fold; `devicePixelRatio`
   capped at 2; textures compressed (KTX2/Draco for models).

3. **Build the accessible baseline first.** Content and navigation work
   with motion off and without WebGL. Then layer motion on:
   - honor `prefers-reduced-motion` (`gsap.matchMedia()`, Motion's
     `useReducedMotion`, or a CSS media query) — reduce to fades, don't
     just speed up
   - a static image or poster when WebGL is unavailable or the context is lost
   - no autoplaying motion over 5s without a pause control; nothing that
     flashes more than 3 times per second
   - focus order and keyboard access unchanged by pinned sections

4. **Clean up.** Kill tweens/ScrollTriggers on unmount (`gsap.context()`
   / `useGSAP`), dispose three.js geometries, materials, textures, and the
   renderer; stop the render loop when off-screen.

5. **Verify with numbers.** Performance panel trace (no long frames
   during the animation), Lighthouse LCP/CLS, reduced-motion toggled on,
   WebGL disabled. For a browser check use `ego-browser`. Report the
   numbers; "looks smooth" is not evidence.
   Check each number against the budget; if one misses, fix and re-measure until it passes (max 3 attempts, then report what still fails).

6. **Hand off** multi-file UI builds to the `frontend-engineer` subagent
   with the effect list, the chosen stack, and the budget from step 2.

## Reference

- `reference/stack.md` — effect → tool table, three.js/R3F setup rules,
  performance budget, accessibility checklist.
