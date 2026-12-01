/* No FMOD, display server, game, or audio device. */
#include <stdbool.h>
int starts, stops, cards, updates, forwarded, current = -1;
float gain;
bool looping[2];
bool native_playing;
bool load(void *,void *,int,bool) __asm__("_ZN12musicsoundst8set_songERNSt7__cxx1112basic_stringIcSt11char_traitsIcESaIcEEEib");
bool load(void *s,void *f,int slot,bool loop) { (void)s;(void)f;if(slot>=101&&slot<=102)looping[slot-101]=loop;return true; }
void start(void *,int) __asm__("_ZN7dfaudio15musicsound_info10start_songEi");
void start(void *s,int slot) { (void)s;current=slot;++starts;native_playing=true; }
void stop(void *) __asm__("_ZN7dfaudio15musicsound_info9stop_songEv");
void stop(void *s) { (void)s;current=-1;++stops;native_playing=false; }
void card(void *) __asm__("_ZN7dfaudio15musicsound_info9stop_cardEv");
void card(void *s) { (void)s;++cards; }
void volume(void *,float) __asm__("_ZN7dfaudio15musicsound_info15set_song_volumeEf");
void volume(void *s,float v) { (void)s;gain=v; }
bool playing(const void *) __asm__("_ZNK7dfaudio15musicsound_info15is_song_playingEv");
bool playing(const void *s) { (void)s;return native_playing; }
void update(void *) __asm__("_ZN12musicsoundst6updateEv");
void update(void *s) { (void)s;++updates; }
void background(void *,int) __asm__("_ZN12musicsoundst20startbackgroundmusicEi");
void background(void *s,int v) { (void)s;(void)v;++forwarded; }
void start_card(void *,int) __asm__("_ZN12musicsoundst10start_cardEi");
void start_card(void *s,int v) { (void)s;(void)v;++forwarded; }
void stop_music(void *) __asm__("_ZN12musicsoundst9stop_songEv");
void stop_music(void *s) { (void)s;++forwarded; }
void song_volume(void *,float) __asm__("_ZN12musicsoundst15set_song_volumeEf");
void song_volume(void *s,float v) { (void)s;(void)v;++forwarded; }
int get_song(void *) __asm__("_ZN12musicsoundst16get_song_playingEv");
int get_song(void *s) { (void)s;return 4; }
void reset(void *) __asm__("_ZN12musicsoundst15reset_all_audioEv");
void reset(void *s) { (void)s;native_playing=false; }
