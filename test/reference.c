#define STB_VORBIS_HEADER_ONLY
#include "stb_vorbis.c"

/* Leave structure returns on the C side of the FFI boundary. */
int reference_channels(stb_vorbis *f) { return stb_vorbis_get_info(f).channels; }
unsigned reference_sample_rate(stb_vorbis *f) { return stb_vorbis_get_info(f).sample_rate; }
int reference_max_frame_size(stb_vorbis *f) { return stb_vorbis_get_info(f).max_frame_size; }
const char *reference_vendor(stb_vorbis *f) { return stb_vorbis_get_comment(f).vendor; }
int reference_comment_count(stb_vorbis *f) { return stb_vorbis_get_comment(f).comment_list_length; }
const char *reference_comment(stb_vorbis *f, int i) { return stb_vorbis_get_comment(f).comment_list[i]; }
