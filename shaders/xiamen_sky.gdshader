shader_type sky;

#include "res://shaders/xiamen_panorama.gdshaderinc"

void sky() {
	COLOR = panorama(EYEDIR);
}
