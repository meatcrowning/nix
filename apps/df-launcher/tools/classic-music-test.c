/* Uses shipped FMOD libraries and banks, never the DF executable. Selects
 * and verifies NOSOUND before initializing; no audio device or compositor.
 * Run in a scratch directory with data/sound linked to DF's sound directory.
 */
#include "../classic-music.c"
#include <assert.h>
#include <time.h>

#define BIND(var, name, type) type var = (type)dlsym(RTLD_DEFAULT,name); assert(var)
typedef int (*create_fn)(void **,unsigned);
typedef int (*core_fn)(void *,void **);
typedef int (*set_output_fn)(void *,int);
typedef int (*get_output_fn)(void *,int *);
typedef int (*init_fn)(void *,int,unsigned,unsigned,void *);
typedef int (*bank_fn)(void *,const char *,unsigned,void **);
typedef int (*mode_fn)(void *,unsigned *);
typedef int (*position_fn)(void *,unsigned *,unsigned);
typedef int (*gain_fn)(void *,float);
typedef int (*audibility_fn)(void *,float *);

static void observation(int value)
{
    FILE *f=fopen(state_path,"w");assert(f);fprintf(f,"%d\n",value);fclose(f);
}
static void frames(void *system)
{
    for(int i=0;i<10;++i) {
        assert(!update_music(system));
        struct timespec delay={0,10000000};nanosleep(&delay,NULL);
    }
}
int main(int argc,char **argv)
{
    assert(argc==4 && !supported);
    assert(dlopen(argv[1],RTLD_NOW|RTLD_GLOBAL));
    assert(dlopen(argv[2],RTLD_NOW|RTLD_GLOBAL));
    BIND(create,"FMOD_Studio_System_Create",create_fn);
    BIND(core_system,"FMOD_Studio_System_GetCoreSystem",core_fn);
    BIND(set_output,"FMOD_System_SetOutput",set_output_fn);
    BIND(get_output,"FMOD_System_GetOutput",get_output_fn);
    BIND(init,"FMOD_Studio_System_Initialize",init_fn);
    BIND(load_bank,"FMOD_Studio_System_LoadBankFile",bank_fn);
    BIND(sound_mode,"FMOD_Sound_GetMode",mode_fn);
    BIND(position,"FMOD_Channel_GetPosition",position_fn);
    BIND(set_gain,"FMOD_Studio_Bus_SetVolume",gain_fn);
    BIND(audibility,"FMOD_Channel_GetAudibility",audibility_fn);
    void *system=NULL,*engine=NULL,*bank=NULL;
    assert(!create(&system,0x00020300));
    assert(!core_system(system,&engine));
    assert(!set_output(engine,2)); /* FMOD_OUTPUTTYPE_NOSOUND: no audio device. */
    int output=-1;assert(!get_output(engine,&output) && output==2);
    assert(!init(system,64,0,0,NULL));
    assert(!get_output(engine,&output) && output==2);
    assert(!load_bank(system,"data/sound/audio/banks/Desktop/Master.bank",0,&bank));
    assert(!load_bank(system,"data/sound/audio/banks/Desktop/Master.strings.bank",0,&bank));
    supported=true;state_path=argv[3];
    observation(TITLE);frames(system);assert(playing==TITLE && channel && streams[0]);
    start_music(NULL,21);start_card(NULL,3);
    assert(get_song(NULL)==TITLE); /* modern event/card requests stay suppressed */
    unsigned flags=0;assert(!sound_mode(streams[0],&flags) && (flags&2));
    void *first_channel=channel;
    unsigned before=0,after=0;assert(!position(channel,&before,1)); /* FMOD_TIMEUNIT_MS */
    frames(system);assert(channel==first_channel && !position(channel,&after,1) && after>before);
    float baseline=0;assert(!audibility(channel,&baseline) && baseline>0);
    assert(!set_gain(bus,0));assert(!flush(system));frames(system);
    float gain=-1;assert(!audibility(channel,&gain) && gain<0.001f);
    assert(!set_gain(bus,0.6f));assert(!flush(system));frames(system);
    assert(!audibility(channel,&gain) && gain/baseline>0.59f && gain/baseline<0.61f);
    void *master=NULL;assert(!get_bus(system,"bus:/",&master));
    assert(!set_gain(master,0));assert(!flush(system));frames(system);
    assert(!audibility(channel,&gain) && gain<0.001f);
    assert(!set_gain(master,1));assert(!flush(system));
    observation(SILENT);frames(system);assert(!channel && playing==SILENT);
    observation(FORTRESS);frames(system);assert(channel && playing==FORTRESS && streams[1]);
    assert(!sound_mode(streams[1],&flags) && (flags&2));
    observation(DISABLED);frames(system);assert(!channel && !owner && !streams[0] && !streams[1]);
    observation(TITLE);frames(system);assert(channel && playing==TITLE);
    assert(!unload_music(system));assert(!channel && !owner);
    assert(!release_music(system));
    puts("real FMOD NOSOUND: both Ogg streams, looping, continuity, silence, music/master gains and teardown passed");
}
