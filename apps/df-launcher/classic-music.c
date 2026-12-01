#define _GNU_SOURCE
#include <dlfcn.h>
#include <link.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* DF's old Song IDs are not FMOD event IDs in 53.17. Stream the bundled
 * recordings through the real Songs bus instead. No DF object offsets used.
 * Gate scheduling hooks and pause-menu IDs to the verified Linux release.
 */
enum { DISABLED = -2, SILENT = -1, TITLE = 101, FORTRESS = 102 };
static bool supported;
static const char *state_path;
static int mode = TITLE, playing = SILENT;
static void *owner, *bus, *group, *core, *channel, *streams[2];
static int (*get_core)(void *, void **), (*get_bus)(void *, const char *, void **);
static int (*lock_bus)(void *), (*unlock_bus)(void *), (*flush)(void *);
static int (*bus_group)(void *, void **), (*stop_events)(void *, int);
static int (*create_stream)(void *, const char *, unsigned, void *, void **);
static int (*play_sound)(void *, void *, void *, int, void **);
static int (*stop_channel)(void *), (*release_sound)(void *), (*channel_playing)(void *, int *);
static int (*pause_channel)(void *, int);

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
    if (supported) fprintf(stderr,"classic-df-music: DF 53.17 stream controller ready\n");
    else fprintf(stderr,"classic-df-music: unsupported executable; leaving audio unchanged\n");
}

static bool resolve_api(void)
{
#define RESOLVE(var, name) do { if (!var) var = dlsym(RTLD_NEXT,name); if (!var) return false; } while (0)
    RESOLVE(get_core,"FMOD_Studio_System_GetCoreSystem");
    RESOLVE(get_bus,"FMOD_Studio_System_GetBus");
    RESOLVE(lock_bus,"FMOD_Studio_Bus_LockChannelGroup");
    RESOLVE(unlock_bus,"FMOD_Studio_Bus_UnlockChannelGroup");
    RESOLVE(flush,"FMOD_Studio_System_FlushCommands");
    RESOLVE(bus_group,"FMOD_Studio_Bus_GetChannelGroup");
    RESOLVE(stop_events,"FMOD_Studio_Bus_StopAllEvents");
    RESOLVE(create_stream,"FMOD_System_CreateStream");
    RESOLVE(play_sound,"FMOD_System_PlaySound");
    RESOLVE(stop_channel,"FMOD_Channel_Stop");
    RESOLVE(pause_channel,"FMOD_Channel_SetPaused");
    RESOLVE(release_sound,"FMOD_Sound_Release");
    RESOLVE(channel_playing,"FMOD_Channel_IsPlaying");
#undef RESOLVE
    return true;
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

static bool active(void) { return supported && mode != DISABLED; }

static void stop_stream(void)
{
    if (channel) stop_channel(channel);
    channel = NULL; playing = SILENT;
}

static void release_streams(void)
{
    stop_stream();
    for (int i=0; i<2; ++i) {
        if (streams[i]) release_sound(streams[i]);
        streams[i] = NULL;
    }
    if (bus) unlock_bus(bus);
    bus = group = core = owner = NULL;
}

static bool attach(void *system)
{
    if (group) return true;
    void *candidate;
    if (get_core(system,&core) || get_bus(system,"bus:/Music/Songs",&candidate)) return false;
    if (lock_bus(candidate)) return false;
    if (flush(system) || bus_group(candidate,&group)) {
        unlock_bus(candidate); group = NULL; return false;
    }
    bus = candidate; owner = system;
    /* Clear only existing music; ambience and effects buses stay untouched. */
    stop_events(bus,1);
    if (!get_bus(system,"bus:/Music/Cards",&candidate)) stop_events(candidate,1);
    return true;
}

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

int get_song(void *) __asm__("_ZN12musicsoundst16get_song_playingEv");
int get_song(void *self)
{
    static int (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN12musicsoundst16get_song_playingEv");
    return active() ? playing : real(self);
}

int update_music(void *) __asm__("_ZN4FMOD6Studio6System6updateEv");
int update_music(void *system)
{
    static int (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN4FMOD6Studio6System6updateEv");
    if (supported && resolve_api()) {
        read_mode();
        if (owner && owner != system) release_streams();
        if (mode == DISABLED) {
            if (owner) release_streams();
        } else if (attach(system)) {
            if (playing != mode) stop_stream();
            int running = 0;
            if (channel && (channel_playing(channel,&running) || !running)) stop_stream();
            if (mode >= TITLE && !channel) {
                int index = mode-TITLE;
                const char *file = index ? "data/sound/song_game.ogg" : "data/sound/song_title.ogg";
                /* FMOD_LOOP_NORMAL | FMOD_2D. createStream handles streaming. */
                if (!streams[index]) {
                    int result = create_stream(core,file,0x2|0x8,NULL,&streams[index]);
                    if (result) {
                        fprintf(stderr,"classic-df-music: stream error %d: %s\n",result,file);
                        mode = SILENT;
                        return real(system);
                    }
                }
                int result = play_sound(core,streams[index],group,1,&channel);
                if (!result) result = pause_channel(channel,0);
                if (result) {
                    stop_stream();
                    fprintf(stderr,"classic-df-music: playback error %d\n",result);
                } else {
                    playing = mode;
                    fprintf(stderr,"classic-df-music: %s loop through Music/Songs bus\n",index ? "fortress" : "title");
                }
            }
        }
    }
    return real(system);
}

int unload_music(void *) __asm__("_ZN4FMOD6Studio6System9unloadAllEv");
int unload_music(void *system)
{
    static int (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN4FMOD6Studio6System9unloadAllEv");
    if (supported && owner == system && resolve_api()) release_streams();
    return real(system);
}

int release_music(void *) __asm__("_ZN4FMOD6Studio6System7releaseEv");
int release_music(void *system)
{
    static int (*real)(void *);
    if (!real) real = dlsym(RTLD_NEXT,"_ZN4FMOD6Studio6System7releaseEv");
    if (supported && owner == system && resolve_api()) release_streams();
    return real(system);
}
