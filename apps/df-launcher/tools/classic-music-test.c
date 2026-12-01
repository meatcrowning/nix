#include "../classic-music.c"
#include <assert.h>
extern int starts, stops, cards, updates, forwarded, current;
extern float gain;
extern bool looping[2], native_playing;
static void observation(int value)
{
    FILE *f=fopen(state_path,"w");assert(f);fprintf(f,"%d\n",value);fclose(f);
}
int main(int argc,char **argv)
{
    assert(argc==2 && !supported);
    dl_iterate_phdr(check_build,NULL);
    assert(!supported);
    /* A normal executable is rejected by the production constructor. Enable
     * the controller explicitly only inside this device-free mock harness.
     */
    supported=true;state_path=argv[1];
    char self[0x4100]={0};void *internal=self;bool on=true;
    memcpy(self+0x40c8,&internal,sizeof(internal));memcpy(self+0x40e8,&on,sizeof(on));
    assert(load_song(self,NULL,TITLE,false));assert(load_song(self,NULL,FORTRESS,false));
    assert(looping[0] && looping[1]);
    observation(TITLE);update_music(self);assert(starts==1 && current==TITLE && gain==1);
    for(int i=0;i<20;++i)update_music(self);
    assert(starts==1); /* menus/pausing never restart a playing song */
    start_music(self,21);start_card(self,3);stop_music(self);song_volume(self,0);
    assert(forwarded==0 && current==TITLE);
    observation(SILENT);update_music(self);assert(current==-1);
    observation(FORTRESS);update_music(self);assert(current==FORTRESS && starts==2);
    native_playing=false;update_music(self);assert(starts==3); /* recover stream loss */
    observation(TITLE);update_music(self);assert(current==TITLE && starts==4);
    observation(DISABLED);update_music(self);assert(current==-1);
    start_music(self,21);start_card(self,3);stop_music(self);song_volume(self,0);
    assert(forwarded==4 && get_song(self)==4);
    observation(999);update_music(self);assert(current==-1 && get_song(self)==-1);
    observation(FORTRESS);update_music(self);assert(current==FORTRESS);
    reset_music(self);update_music(self);assert(current==FORTRESS);
    supported=false;start_music(self,21);update_music(self);assert(forwarded==5);
    assert(cards>0 && updates>20 && stops>0);
    puts("classic music: looping, transitions, silence, event suppression, recovery and passthrough passed");
}
