// Crinza patch (not part of upstream video_player_android).

package io.flutter.plugins.videoplayer;

import android.content.Context;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.media3.common.C;
import androidx.media3.common.audio.AudioProcessor;
import androidx.media3.common.audio.SonicAudioProcessor;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.DefaultAudioSink;
import java.nio.ByteBuffer;

/**
 * Renderers used by every lecture player.
 *
 * <ul>
 *   <li><b>Decoder fallback:</b> if the phone's hardware video decoder refuses to start
 *       ("MediaCodecVideoRenderer error ... format_supported=YES"), try the next decoder (usually
 *       the software one) instead of failing playback.
 *   <li><b>48 kHz audio:</b> some phones (seen on Xiaomi M2101K6P, Android 13) cannot open an
 *       AudioTrack at 44,100 Hz ("ERROR_CODE_AUDIO_TRACK_INIT_FAILED / Cannot create AudioTrack,
 *       Config(44100, 12, ...)"), even after a restart, while Netflix/YouTube (48 kHz) play fine.
 *       We resample to 48,000 Hz in the app, so the phone only ever gets the rate it handles.
 *       Audio already at 48 kHz passes through untouched.
 * </ul>
 */
public final class CrinzaRenderersFactory extends DefaultRenderersFactory {
  static final int OUTPUT_SAMPLE_RATE_HZ = 48_000;
  /** Filter with: adb logcat -s CrinzaAudio */
  private static final String TAG = "CrinzaAudio";

  public CrinzaRenderersFactory(@NonNull Context context) {
    super(context);
    setEnableDecoderFallback(true);
  }

  @Override
  protected AudioSink buildAudioSink(
      @NonNull Context context,
      boolean enableFloatOutput,
      boolean enableAudioTrackPlaybackParams) {
    return new DefaultAudioSink.Builder(context)
        // 16-bit PCM: the resampler only works on 16-bit, and it is what AAC decodes to.
        .setEnableFloatOutput(false)
        // Keep playback speed in the app's own Sonic stage (works with the resampled stream).
        .setEnableAudioTrackPlaybackParams(false)
        .setAudioProcessors(new AudioProcessor[] {new ResampleTo48kProcessor()})
        .build();
  }

  /**
   * Resamples 16-bit PCM to 48 kHz. It is inactive (stream untouched) when the input is
   * already 48 kHz or not 16-bit PCM, so it can never refuse a format and break playback.
   */
  private static final class ResampleTo48kProcessor implements AudioProcessor {
    private final SonicAudioProcessor sonic = new SonicAudioProcessor();
    private boolean active;

    ResampleTo48kProcessor() {
      sonic.setOutputSampleRateHz(OUTPUT_SAMPLE_RATE_HZ);
    }

    @Override
    public AudioFormat configure(AudioFormat inputAudioFormat) throws UnhandledAudioFormatException {
      if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT
          || inputAudioFormat.sampleRate == OUTPUT_SAMPLE_RATE_HZ
          || inputAudioFormat.sampleRate <= 0) {
        active = false;
        Log.i(TAG, "Audio " + inputAudioFormat.sampleRate + " Hz, encoding "
            + inputAudioFormat.encoding + ", " + inputAudioFormat.channelCount
            + " ch -> played as-is (no resampling)");
        return AudioFormat.NOT_SET;
      }
      AudioFormat out = sonic.configure(inputAudioFormat);
      active = sonic.isActive();
      Log.i(TAG, "Audio " + inputAudioFormat.sampleRate + " Hz, "
          + inputAudioFormat.channelCount + " ch -> resampling to " + out.sampleRate
          + " Hz (active=" + active + ")");
      return out;
    }

    @Override
    public boolean isActive() {
      return active;
    }

    @Override
    public void queueInput(ByteBuffer inputBuffer) {
      sonic.queueInput(inputBuffer);
    }

    @Override
    public void queueEndOfStream() {
      sonic.queueEndOfStream();
    }

    @Override
    public ByteBuffer getOutput() {
      return sonic.getOutput();
    }

    @Override
    public boolean isEnded() {
      return sonic.isEnded();
    }

    @Override
    public long getDurationAfterProcessorApplied(long durationUs) {
      return active ? sonic.getDurationAfterProcessorApplied(durationUs) : durationUs;
    }

    @Override
    public void flush() {
      // Sonic only implements flush(StreamMetadata); its no-arg flush() throws.
      sonic.flush(StreamMetadata.DEFAULT);
    }

    @Override
    public void flush(StreamMetadata streamMetadata) {
      sonic.flush(streamMetadata);
    }

    @Override
    public void reset() {
      sonic.reset();
      active = false;
    }
  }
}
