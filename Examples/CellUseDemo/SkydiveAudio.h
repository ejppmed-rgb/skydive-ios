#import <WebRTC/RTCAudioDevice.h>

// The session owner explicitly starts and stops the physical microphone.
// WebRTC negotiation alone must never turn it on.
@interface SkydiveAudio : NSObject <RTCAudioDevice>
- (BOOL)startCapture;
- (void)stopCapture;
// Mixes 48 kHz mono reply audio into the call output. The microphone feed is
// silent while it plays, until the user talks over it. Returns samples taken.
- (NSUInteger)writeSpeech:(const int16_t *)samples count:(NSUInteger)count;
- (void)clearSpeech;
// The user talked over the reply. Playback stays cut until clearSpeech.
@property(nonatomic,readonly) BOOL interrupted;
// A reply is still playing.
@property(nonatomic,readonly) BOOL speaking;
// Seconds since the microphone last heard someone talk.
@property(nonatomic,readonly) double quietSeconds;
@property(nonatomic,readonly) uint64_t waveformSnapshot;
@property(nonatomic,readonly) NSUInteger inputFrames;
@property(nonatomic,readonly) NSUInteger deliveredFrames;
@property(nonatomic,readonly) BOOL hasSignal;
@property(nonatomic,readonly) int32_t lastStatus;
@end
