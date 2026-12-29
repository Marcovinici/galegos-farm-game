shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec2 uv_tile = vec2(1.5, 1.8);
uniform vec3 asphalt_tint : source_color = vec3(0.72, 0.73, 0.75);
uniform vec3 shoulder_tint : source_color = vec3(0.46, 0.39, 0.31);
uniform vec3 yellow_line_color : source_color = vec3(0.95, 0.74, 0.10);
uniform vec3 white_line_color : source_color = vec3(0.91, 0.92, 0.90);

void fragment() {
	vec2 tiled_uv = UV * uv_tile;
	vec3 alb = texture(albedo_tex, tiled_uv).rgb * asphalt_tint;
	float rough = clamp(texture(roughness_tex, tiled_uv).r * 1.05, 0.45, 0.96);

	// Desgaste sutil nas trilhas de pneus das duas faixas
	float track_l = exp(-pow((UV.y - 0.30) / 0.10, 2.0));
	float track_r = exp(-pow((UV.y - 0.70) / 0.10, 2.0));
	alb *= 1.0 - 0.10 * (track_l + track_r);

	// Faixa central amarela tracejada (padrão rodovia brasileira)
	float center_band = 1.0 - smoothstep(0.011, 0.016, abs(UV.y - 0.5));
	float dash_cycle = fract(UV.x * 0.62);
	float dash_mask = smoothstep(0.02, 0.05, dash_cycle) * (1.0 - smoothstep(0.46, 0.49, dash_cycle));
	float yellow_mask = center_band * dash_mask;

	// Faixas laterais brancas contínuas
	float white_l = 1.0 - smoothstep(0.008, 0.013, abs(UV.y - 0.09));
	float white_r = 1.0 - smoothstep(0.008, 0.013, abs(UV.y - 0.91));
	float white_mask = clamp(white_l + white_r, 0.0, 1.0);

	// Saia lateral (acostamento/terra) fora de [0.0, 1.0]
	float skirt = clamp(max(-UV.y, UV.y - 1.0) * 10.0, 0.0, 1.0);
	float paint_fade = 1.0 - skirt;

	// Aplica faixas preservando textura sutil do asfalto por baixo
	float asphalt_grain = clamp(alb.r * 2.2, 0.78, 1.0);
	alb = mix(alb, yellow_line_color * asphalt_grain, yellow_mask * paint_fade * 0.92);
	alb = mix(alb, white_line_color * asphalt_grain, white_mask * paint_fade * 0.90);
	alb = mix(alb, shoulder_tint, skirt * 0.85);

	ALBEDO = alb;
	ROUGHNESS = mix(rough, 0.62, max(yellow_mask, white_mask) * paint_fade * 0.6);
	METALLIC = 0.0;
	NORMAL_MAP = texture(normal_tex, tiled_uv).rgb;
	NORMAL_MAP_DEPTH = mix(0.85, 0.35, skirt);
}
