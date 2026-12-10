shader_type spatial;
render_mode cull_disabled;
// world_building.gdshader for a building an aircraft has gone through: holes
// discarded, the inside of the shell visible. See building_holes.gdshaderinc.
#define DAMAGED
#include "res://shaders/world_building.gdshaderinc"
