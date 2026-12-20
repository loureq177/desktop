#version 440

// Generative GPU screensaver: Topographic isolines, Orbital harmonics, and Phosphor cascade.
// Rebuild after editing: /usr/lib/qt6/bin/qsb --qt6 -o screensaver.frag.qsb screensaver.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
	mat4 qt_Matrix;
	float qt_Opacity;
	float uTime;
	float uMode;
	vec2 uResolution;
	vec4 uBg;
	vec4 uMuted;
	vec4 uBlue;
	vec4 uPurple;
	vec4 uTeal;
	vec4 uBright;
};

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash12(i);
	float b = hash12(i + vec2(1.0, 0.0));
	float c = hash12(i + vec2(0.0, 1.0));
	float d = hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(0.80, -0.60, 0.60, 0.80);
	for (int i = 0; i < 4; i++) {
		v += a * noise(p);
		p = rot * p * 2.02 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

float segDist(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-5), 0.0, 1.0);
	return length(pa - ba * h);
}

vec3 deepBg() {
	// Keep lighter themes (Nord, Everforest, Gruvbox) deep and high-contrast without washing out hues.
	float lum = dot(uBg.rgb, vec3(0.2126, 0.7152, 0.0722));
	float darken = mix(1.0, 0.52, smoothstep(0.03, 0.16, lum));
	return uBg.rgb * darken;
}

vec3 palette(float h) {
	vec3 valley = mix(deepBg(), uMuted.rgb, 0.55);
	vec3 low = mix(valley, uBlue.rgb, smoothstep(0.15, 0.52, h));
	vec3 mid = mix(low, uPurple.rgb, smoothstep(0.48, 0.76, h));
	return mix(mid, uTeal.rgb, smoothstep(0.72, 0.96, h));
}

vec3 renderTopo(vec2 px, vec2 uv, float t) {
	float aspect = uResolution.x / max(uResolution.y, 1.0);
	vec2 p = (uv - 0.5) * vec2(aspect, 1.0) * 2.6;

	// Gentle domain warping creates organic, slowly breathing elevation ridges.
	vec2 q = vec2(
		fbm(p + vec2(t * 0.032, -t * 0.021)),
		fbm(p + vec2(5.2 - t * 0.025, 1.3 + t * 0.029))
	);
	float rawH = fbm(p + 1.35 * q + vec2(t * 0.014, t * 0.011));
	float h = clamp((rawH - 0.16) / 0.68, 0.0, 1.0);

	// Analytic anti-aliased contour isolines at two scales (minor + major index contours).
	// Use unclamped rawH so deep valleys/peaks stay smooth instead of flat-clamping on a contour.
	float levels = 11.0;
	float scaled = rawH * levels / 0.68;
	float f = abs(fract(scaled - 0.5) - 0.5);
	float fw = max(fwidth(scaled), 0.002);
	float minorLine = 1.0 - smoothstep(0.0, fw * 1.35, f);

	float majorScaled = rawH * (levels / 3.0) / 0.68;
	float fm = abs(fract(majorScaled - 0.5) - 0.5);
	float fwm = max(fwidth(majorScaled), 0.002);
	float majorLine = 1.0 - smoothstep(0.0, fwm * 1.8, fm);
	float majorGlow = exp(-fm * 10.0) * 0.22;

	vec3 tint = palette(h);
	vec3 col = deepBg();

	// Subtle atmospheric depth wash on elevated plateaus.
	col += tint * smoothstep(0.35, 0.95, h) * 0.065;

	// Faint precision coordinate crosshairs on a 128 px grid.
	vec2 cell = mod(px + 64.0, 128.0) - 64.0;
	float crossArm = (abs(cell.x) < 0.75 && abs(cell.y) < 4.5) || (abs(cell.y) < 0.75 && abs(cell.x) < 4.5) ? 1.0 : 0.0;
	col = mix(col, mix(uMuted.rgb, tint, 0.45), crossArm * (0.12 + 0.16 * h));

	// Minor and major contours with subtle luminous halo.
	col += tint * minorLine * (0.20 + 0.28 * h);
	col += mix(tint, uBright.rgb, 0.25) * majorLine * (0.45 + 0.35 * h);
	col += tint * majorGlow * (0.5 + 0.5 * h);

	return col;
}

vec3 renderConstellation(vec2 px, vec2 uv, float t) {
	vec3 col = deepBg();
	vec2 res = max(uResolution, vec2(1.0));

	// Layered smooth harmonic interference ribbons with soft glow and razor-sharp crests.
	for (int w = 0; w < 4; w++) {
		float wf = float(w);
		float freq = 2.4 + wf * 1.15;
		float speed = (0.28 - wf * 0.045) * (w % 2 == 0 ? 1.0 : -1.0);
		float center = 0.26 + wf * 0.16
			+ sin(uv.x * freq * 3.14159 + t * speed + wf * 1.7) * (0.09 + wf * 0.015)
			+ cos(uv.x * freq * 1.57 + t * speed * 0.7 - wf) * 0.045;
		float dPx = abs(uv.y - center) * res.y;
		vec3 tint = w == 0 ? uBlue.rgb : w == 1 ? uPurple.rgb : w == 2 ? uTeal.rgb : mix(uBlue.rgb, uTeal.rgb, 0.5);
		float core = 1.0 - smoothstep(0.6, 2.0, dPx);
		float halo = exp(-dPx * 0.022) * 0.18;
		float fine = exp(-dPx * 0.14) * 0.28;
		col += tint * (halo + fine) + mix(tint, uBright.rgb, 0.35) * core * 0.42;
	}

	// Drifting orbital nodes connected by delicate distance-faded sightlines.
	const int N = 10;
	vec2 pts[N];
	for (int i = 0; i < N; i++) {
		float fi = float(i);
		float a = t * (0.09 + mod(fi, 4.0) * 0.028) + fi * 1.17;
		float rx = res.x * (0.16 + mod(fi, 5.0) * 0.075);
		float ry = res.y * (0.15 + mod(fi * 3.0, 4.0) * 0.085);
		pts[i] = res * 0.5 + vec2(cos(a) * rx, sin(a * 0.81 + fi) * ry);
	}

	float maxLink = min(res.x, res.y) * 0.34;
	for (int i = 0; i < N; i++) {
		for (int j = i + 1; j < N; j++) {
			float dist = length(pts[i] - pts[j]);
			if (dist < maxLink) {
				float sd = segDist(px, pts[i], pts[j]);
				float fade = pow(1.0 - dist / maxLink, 1.6);
				float line = (1.0 - smoothstep(0.4, 1.5, sd)) * fade;
				col += uBlue.rgb * line * 0.30;
			}
		}
	}

	for (int i = 0; i < N; i++) {
		float d = length(px - pts[i]);
		vec3 tint = (i % 2 == 0) ? uTeal.rgb : uPurple.rgb;
		float dotCore = 1.0 - smoothstep(1.8, 3.2, d);
		float ring = (i % 3 == 0) ? (1.0 - smoothstep(0.5, 1.5, abs(d - 8.5))) * 0.55 : 0.0;
		float glow = exp(-d * 0.075) * 0.35;
		col += tint * (glow + ring) + mix(tint, uBright.rgb, 0.55) * dotCore * 0.85;
	}

	return col;
}

// Crisp procedural 3x5 glyph pattern inside each cell.
float glyphMask(vec2 local, float seed) {
	if (local.x < 0.22 || local.x > 0.78 || local.y < 0.18 || local.y > 0.82)
		return 0.0;
	vec2 g = floor(vec2((local.x - 0.22) / 0.56 * 3.0, (local.y - 0.18) / 0.64 * 5.0));
	float bit = hash12(vec2(seed * 19.3 + g.x * 7.1, seed * 31.7 + g.y * 13.3));
	return step(0.44, bit);
}

vec3 renderCascade(vec2 px, vec2 uv, float t) {
	vec3 col = deepBg();
	vec2 cellSize = vec2(18.0, 24.0);
	vec2 grid = px / cellSize;
	vec2 cellId = floor(grid);
	vec2 local = fract(grid);

	float colSeed = hash12(vec2(cellId.x, 42.7));
	// Keep density calm and airy across columns.
	if (colSeed < 0.34)
		return col;

	int layer = int(mod(cellId.x, 3.0));
	float speed = layer == 0 ? 2.4 : layer == 1 ? 3.8 : 5.4;
	float period = (uResolution.y / cellSize.y) + 18.0 + floor(colSeed * 16.0);
	float trailLen = 8.0 + floor(hash12(vec2(cellId.x, 9.1)) * 12.0);
	float headY = mod(colSeed * period + t * speed, period);
	float distBehind = headY - (grid.y);
	if (distBehind < 0.0)
		distBehind += period;

	if (distBehind <= trailLen) {
		float k = clamp(1.0 - distBehind / trailLen, 0.0, 1.0);
		float tick = floor(t * 2.2 + colSeed * 40.0 + cellId.y * 0.35);
		float mask = glyphMask(local, hash12(vec2(cellId.x, cellId.y + tick)));
		vec3 tint = layer == 0 ? uBlue.rgb : layer == 1 ? uPurple.rgb : uTeal.rgb;

		// Smooth continuous head glow + crisp glyph trail.
		float headGlow = exp(-distBehind * 1.45);
		float depthGain = layer == 2 ? 0.78 : layer == 1 ? 0.55 : 0.38;
		col += tint * (k * k * depthGain * (0.22 + 0.78 * mask));
		col += mix(tint, uBright.rgb, 0.7) * headGlow * (0.35 + 0.65 * mask);
	}

	// Ultra-subtle phosphor scanline modulation.
	float scan = 0.96 + 0.04 * sin(px.y * 1.5707);
	return col * scan;
}

void main() {
	vec2 uv = qt_TexCoord0;
	vec2 px = uv * uResolution;
	vec3 col;
	if (uMode > 1.5)
		col = renderCascade(px, uv, uTime);
	else if (uMode > 0.5)
		col = renderConstellation(px, uv, uTime);
	else
		col = renderTopo(px, uv, uTime);

	// Calm peripheral vignette so edges melt smoothly into the bezel.
	vec2 dv = (uv - 0.5) * 1.35;
	float vig = 1.0 - dot(dv, dv) * 0.24;
	col = mix(deepBg() * 0.72, col, clamp(vig, 0.0, 1.0));

	fragColor = vec4(col, 1.0) * qt_Opacity;
}
