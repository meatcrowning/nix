#define _GNU_SOURCE
#include <dlfcn.h>
#include <link.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* DF 53.17 Linux. The only object access is the audio implementation pointer
 * and enabled flag, verified against the shipped music_and_sound_g.h/binary.
 * Playback uses DF's own streams and Music bus: sliders and ambience still
 * belong to the game. Gate these offsets and Song IDs to its ELF build ID.
 */
enum { DISABLED = -2, SILENT = -1, TITLE = 101, FORTRESS = 102 };
static bool supported;
static atomic_bool ready[2];
static const char *state_path;
static int mode = TITLE, playing = SILENT;
static void *owner;

static int check_build(struct dl_phdr_info *info, size_t size, void *data)
{
    (void)size; (void)data;
    static const unsigned char id[] = {
        0xf9,0xd1,0x3d,0x46,0xa8,0xb7,0xe2,0xe8,0xb7,0x0c,
        0x38,0x01,0x27,0xde,0xcf,0x53,0xc4,0x35,0x81,0xbd
    };
    if (info->dlpi_name[0]) return 0;
    for (int i = 0; i < info->dlpi_phnum; ++i) {
        const ElfW(Phdr) *p = &info->dlpi_phdr[i];
        if (p->p_type != PT_NOTE) continue;
        const unsigned char *s = (void *)(info->dlpi_addr + p->p_vaddr);
        const unsigned char *end = s + p->p_memsz;
        while ((size_t)(end-s) >= sizeof(ElfW(Nhdr))) {
            ElfW(Nhdr) n; memcpy(&n, s, sizeof(n)); s += sizeof(n);
            size_t names = ((size_t)n.n_namesz+3)&~(size_t)3;
            size_t desc = ((size_t)n.n_descsz+3)&~(size_t)3;
            if (names > (size_t)(end-s) || desc > (size_t)(end-s)-names) break;
            if (n.n_type == NT_GNU_BUILD_ID && n.n_namesz == 4 &&
                !memcmp(s,"GNU",4) && n.n_descsz == sizeof(id) &&
                !memcmp(s+names,id,sizeof(id))) supported = true;
            s += names+desc;
        }
    }
    return 1;
}

__attribute__((constructor)) static void initialize(void)
{
    state_path = getenv("DF_CLASSIC_MUSIC_STATE");
    if (!state_path) return;
    dl_iterate_phdr(check_build, NULL);
    if (supported) fprintf(stderr,"classic-df-music: DF 53.17 controller ready\n");
    else fprintf(stderr,"classic-df-music: unsupported executable; leaving audio unchanged\n");
}

static void read_mode(void)
{
    FILE *file = state_path ? fopen(state_path,"r") : NULL;
    int next;
    if (file) {
        if (fscanf(file,"%d",&next) == 1 &&
                (next == DISABLED || next == SILENT || next == TITLE || next == FORTRESS)) mode = next;
        else mode = SILENT;
        fclose(file);
    } else mode = SILENT;
}

/* C aliases forward the C++ ABI without constructing a std::string or linking
 * a newer libstdc++ into Steam's runtime. The string argument stays opaque.
 */
bool load_song(void *, void *, int, bool)
    __asm__("_ZN12musicsoundst8set_songERNSt7__cxx1112basic_stringIcSt11char_traitsIcESaIcEEEib");
bool load_song(void *self, void *filename, int slot, bool loops)
{
    static bool (*real)(void *,void *,int,bool);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst8set_songERNSt7__cxx1112basic_stringIcSt11char_traitsIcESaIcEEEib");
    bool classic = supported && (slot == TITLE || slot == FORTRESS);
    bool ok = real(self,filename,slot,classic || loops);
    if (classic) ready[slot-TITLE] = ok;
    return ok;
}

static bool active(void) { return supported && mode != DISABLED; }

void start_music(void *,int) __asm__("_ZN12musicsoundst20startbackgroundmusicEi");
void start_music(void *self,int song)
{
    static void (*real)(void *,int);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst20startbackgroundmusicEi");
    if (!active()) real(self,song);
}

void start_card(void *,int) __asm__("_ZN12musicsoundst10start_cardEi");
void start_card(void *self,int song)
{
    static void (*real)(void *,int);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst10start_cardEi");
    if (!active()) real(self,song);
}

void stop_music(void *) __asm__("_ZN12musicsoundst9stop_songEv");
void stop_music(void *self)
{
    static void (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst9stop_songEv");
    if (!active()) real(self);
}

void song_volume(void *,float) __asm__("_ZN12musicsoundst15set_song_volumeEf");
void song_volume(void *self,float volume)
{
    static void (*real)(void *,float);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst15set_song_volumeEf");
    if (!active()) real(self,volume);
}

int get_song(void *) __asm__("_ZN12musicsoundst16get_song_playingEv");
int get_song(void *self)
{
    static int (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst16get_song_playingEv");
    return active() ? playing : real(self);
}

void update_music(void *) __asm__("_ZN12musicsoundst6updateEv");
void update_music(void *self)
{
    static void (*real)(void *), (*start)(void *,int), (*stop)(void *), (*card_stop)(void *);
    static void (*volume)(void *,float);
    static bool (*is_playing)(const void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst6updateEv");
    if (!supported) { real(self); return; }
    if (!start) {
        start = dlsym(RTLD_DEFAULT,"_ZN7dfaudio15musicsound_info10start_songEi");
        stop = dlsym(RTLD_DEFAULT,"_ZN7dfaudio15musicsound_info9stop_songEv");
        card_stop = dlsym(RTLD_DEFAULT,"_ZN7dfaudio15musicsound_info9stop_cardEv");
        volume = dlsym(RTLD_DEFAULT,"_ZN7dfaudio15musicsound_info15set_song_volumeEf");
        is_playing = dlsym(RTLD_DEFAULT,"_ZNK7dfaudio15musicsound_info15is_song_playingEv");
        if (!start || !stop || !card_stop || !volume || !is_playing) {
            supported = false;
            fprintf(stderr,"classic-df-music: missing native audio API; leaving audio unchanged\n");
            real(self); return;
        }
    }
    read_mode();
    void *internal = NULL;
    memcpy(&internal,(const char *)self+0x40c8,sizeof(internal));
    bool on; memcpy(&on,(const char *)self+0x40e8,sizeof(on));
    if (internal && on) {
        if (owner != internal) { owner = internal; playing = SILENT; }
        int wanted = mode >= TITLE && ready[mode-TITLE] ? mode : SILENT;
        if (mode == DISABLED) wanted = SILENT;
        if (wanted != playing) {
            stop(internal);
            playing = SILENT;
            fprintf(stderr,"classic-df-music: %s\n",mode == DISABLED ? "disabled" :
                    wanted == TITLE ? "title loop" : wanted == FORTRESS ? "fortress loop" : "silence");
        }
        if (active()) {
            card_stop(internal);
            if (wanted >= TITLE && (playing != wanted || !is_playing(internal))) {
                start(internal,wanted); playing = wanted;
            }
            /* Music/master sliders are applied by the native update below.
             * Remove only the modern scheduler's song-specific fades.
             */
            volume(internal,1.0f);
        }
    }
    real(self);
}

void reset_music(void *) __asm__("_ZN12musicsoundst15reset_all_audioEv");
void reset_music(void *self)
{
    static void (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst15reset_all_audioEv");
    real(self); owner = NULL; playing = SILENT;
}
