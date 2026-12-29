#version 330

vec4 default_post_processing(vec4 color);

vec4 window_shader() {
  return default_post_processing(vec4(0.0, 0.0, 0.0, 1.0));
}
