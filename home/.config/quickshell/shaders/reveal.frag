#version 440

// Soft radial bloom revealing the incoming wallpaper from `origin` (normalized 0..1),
// aspect-corrected so the expanding wave stays circular on any display ratio.
// Rebuild after editing: /usr/lib/qt6/bin/qsb --qt6 -o reveal.frag.qsb reveal.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
	mat4 qt_Matrix;
	float qt_Opacity;
	float progress;
	float aspect;
	vec2 origin;
};

layout(binding = 1) uniform sampler2D source;

void main() {
	vec2 scale = vec2(max(aspect, 0.01), 1.0);
	float d = length((qt_TexCoord0 - origin) * scale);

	float d00 = length((vec2(0.0, 0.0) - origin) * scale);
	float d10 = length((vec2(1.0, 0.0) - origin) * scale);
	float d01 = length((vec2(0.0, 1.0) - origin) * scale);
	float d11 = length((vec2(1.0, 1.0) - origin) * scale);
	float maxD = max(max(d00, d10), max(d01, d11));

	float feather = 0.22;
	float radius = clamp(progress, 0.0, 1.0) * (maxD + feather);
	float mask = 1.0 - smoothstep(radius - feather, radius, d);

	// Whisper-subtle optical sheen along the leading edge while sweeping.
	float edge = exp(-pow((d - (radius - feather * 0.45)) / 0.055, 2.0));
	float sheen = edge * sin(clamp(progress, 0.0, 1.0) * 3.14159265) * 0.045;

	vec4 c = texture(source, qt_TexCoord0);
	c.rgb += vec3(sheen) * c.a;
	fragColor = c * (mask * qt_Opacity);
}
