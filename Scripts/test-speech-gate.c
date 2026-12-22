#include "SpeechGate.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
static SpeechGate g; static uint32_t t;
static int16_t tone(float a) { return (int16_t)(a*1.414f*sinf(6.2831853f*300*(t++)/48000.f)); }
// Runs ms of input at RMS level a. Returns the ms at which playback was cut, or -1.
static int run(int ms, float a, bool speaking, double *out) {
    int16_t b[480]; int cut = -1; double e = 0;
    for (int m = 0; m < ms; m += 10) {
        for (int i = 0; i < 480; i++) b[i] = tone(a);
        if (gateProcess(&g,b,480,speaking && cut < 0,true) && cut < 0) cut = m+10;
        for (int i = 0; i < 480; i++) e += (double)b[i]*b[i];
    }
    if (out) *out = sqrt(e/(ms*48.0));
    return cut;
}
static void reset(void) { memset(&g,0,sizeof g); t = 0; }
int main(void) {
    double o;
    reset(); assert(run(500,2000,false,&o)==-1 && o>1900);            // live passes through
    reset(); assert(run(4000,150,true,&o)==-1 && o==0);               // quiet echo: held
    reset(); assert(run(4000,550,true,&o)==-1 && o==0);               // louder steady echo: held
    reset(); run(1000,100,true,&o); int c = run(1000,2500,true,&o);   // user talks over it
    assert(c>=160 && c<=320 && o>1000); assert(g.mode==GateDelayed);
    printf("interrupted after %d ms\n",c);
    run(900,20,false,&o); assert(g.mode==GateLive);                   // pause returns to live
    reset(); run(1000,100,true,&o); assert(run(80,8000,true,&o)==-1); assert(run(1000,100,true,&o)==-1); // a click does not cut
    reset(); run(1000,100,true,&o); run(300,100,false,&o); assert(o==0 && g.mode==GateHeld); // tail
    run(200,100,false,&o); assert(g.mode==GateLive);
    // The first word survives: mark the onset and find it in the output.
    reset(); run(1000,0,true,NULL); int16_t b[480]; int first=-1; bool cut=false;
    for (int m=0;m<1200;m+=10) { for(int i=0;i<480;i++) b[i]=tone(3000);
        cut |= gateProcess(&g,b,480,!cut,true);
        for(int i=0;i<480 && first<0;i++) if (abs(b[i])>300) first=m; }
    printf("onset replayed at %d ms\n",first); assert(first>=0 && first<=410);
    // Not interruptible: never cuts.
    reset(); int16_t z[480]; for (int m=0;m<200;m++) { for(int i=0;i<480;i++) z[i]=tone(5000); assert(!gateProcess(&g,z,480,true,false)); assert(z[100]==0); }
    // Ring: order, saturation, flush, wrap, full.
    SpeechRing r = {0}; r.samples = calloc(SpeechCapacity,2);
    int16_t in[1000], out[1000]; uint64_t w=0, q=0;
    for (int k=0;k<6000;k++) { for(int i=0;i<1000;i++) in[i]=(int16_t)((w+i)%30000); assert(speechWrite(&r,in,1000)==1000); w+=1000;
        memset(out,0,sizeof out); assert(speechMix(&r,out,1000,false)==1000); for(int i=0;i<1000;i++) assert(out[i]==(int16_t)((q+i)%30000)); q+=1000; }
    speechWrite(&r,in,1000); speechFlush(&r); assert(speechPending(&r)==0 && speechMix(&r,out,1000,false)==0);
    for(int i=0;i<1000;i++){in[i]=30000;out[i]=30000;} speechWrite(&r,in,10); speechMix(&r,out,10,false); assert(out[0]==32767);
    size_t total=0,n; while((n=speechWrite(&r,in,1000))) total+=n; assert(total==SpeechCapacity);
    puts("Speech gate and ring passed"); return 0;
}
