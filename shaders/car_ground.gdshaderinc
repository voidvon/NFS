// The sky panorama continues below the horizon with blue ocean. Close to
// the tyres, a downward reflection sees shaded asphalt instead. Use the
// car's up axis in view space so the transition follows the grade.
varying vec3 v_car_up;

float road_occlusion(float height_m, vec3 reflected_view) {
	float low = 1.0 - smoothstep(0.30, 0.50, height_m);
	float downward = 1.0 - smoothstep(-0.18, 0.12, dot(reflected_view, v_car_up));
	return 0.86 * low * downward;
}
