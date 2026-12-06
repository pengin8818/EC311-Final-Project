import numpy as np
import sounddevice as sd
import threading
import time


class AudioEngine:
    """Singleton background audio mixer capable of mixing thousands of concurrent voices."""
    _instance = None
    _lock = threading.Lock()

    def __new__(cls, samplerate=44100, blocksize=1024):
        with cls._lock:
            if cls._instance is None:
                cls._instance = super(AudioEngine, cls).__new__(cls)
                cls._instance._initialize(samplerate, blocksize)
        return cls._instance

    def _initialize(self, samplerate, blocksize):
        self.samplerate = samplerate
        self.blocksize = blocksize
        self.active_voices = []
        self.voices_lock = threading.Lock()

        self.stream = sd.OutputStream(
            samplerate=self.samplerate,
            channels=1,
            callback=self._audio_callback,
            blocksize=self.blocksize,
            dtype=np.float32
        )
        self.stream.start()

    def _audio_callback(self, outdata, frames, time_info, status):
        outdata.fill(0)

        with self.voices_lock:
            finished_voices = []
            for voice in self.active_voices:
                remaining = len(voice['buffer']) - voice['position']
                chunk = min(frames, remaining)

                if chunk > 0:
                    outdata[:chunk, 0] += voice['buffer'][voice['position']:voice['position'] + chunk]
                    voice['position'] += chunk

                if voice['position'] >= len(voice['buffer']):
                    finished_voices.append(voice)

            for voice in finished_voices:
                self.active_voices.remove(voice)

    def play_voice(self, audio_buffer):
        with self.voices_lock:
            self.active_voices.append({
                'buffer': audio_buffer,
                'position': 0
            })


class SoundEffect:
    def __init__(self, wave_type="sine", frequency=440.0,
                 attack=0.01, decay=0.1, sustain_level=0.5, release=0.2,
                 duration=1.0, volume=0.5, samplerate=44100):

        self.wave_type = wave_type.lower()
        self.base_frequency = frequency
        self.attack = attack
        self.decay = decay
        self.sustain_level = sustain_level
        self.release = release
        self.duration = duration
        self.base_volume = volume
        self.samplerate = samplerate

        # Pre-compute default buffer for instant zero-overhead playback
        self.default_buffer = self._synthesize(self.base_frequency, self.base_volume)

    def _synthesize(self, frequency, volume):
        n_samples = int(self.samplerate * self.duration)
        t = np.linspace(0, self.duration, n_samples, endpoint=False)

        # 1. Waveform generation
        phase = 2 * np.pi * frequency * t
        if self.wave_type == "square":
            waveform = np.sign(np.sin(phase))
        else:
            waveform = np.sin(phase)

        # 2. ADSR Envelope generation
        envelope = np.ones(n_samples) * self.sustain_level

        a_samp = int(self.attack * self.samplerate)
        d_samp = int(self.decay * self.samplerate)
        r_samp = int(self.release * self.samplerate)

        if a_samp > 0:
            envelope[:a_samp] = np.linspace(0, 1.0, a_samp)
        if d_samp > 0 and (a_samp + d_samp) <= n_samples:
            envelope[a_samp:a_samp + d_samp] = np.linspace(1.0, self.sustain_level, d_samp)
        if r_samp > 0:
            r_start = n_samples - r_samp
            envelope[r_start:] = np.linspace(self.sustain_level, 0.0, r_samp)

        # 3. Apply envelope and volume scale
        audio = (waveform * envelope * volume).astype(np.float32)
        return audio

    def play(self, frequency=None, volume=None):
        """
        Triggers the sound effect.
        Optionally override pitch (frequency in Hz) or volume on the fly.
        """
        # Fast path: Use pre-computed buffer if no overrides are passed
        if frequency is None and volume is None:
            buffer_to_play = self.default_buffer

        # Medium path: If ONLY volume changes, scale existing buffer instantly (O(N) vector math)
        elif frequency is None and volume is not None:
            scale = volume / self.base_volume if self.base_volume != 0 else volume
            buffer_to_play = self.default_buffer * scale

        # Flexible path: If pitch/frequency changes, generate new buffer on the fly
        else:
            freq = frequency if frequency is not None else self.base_frequency
            vol = volume if volume is not None else self.base_volume
            buffer_to_play = self._synthesize(freq, vol)

        engine = AudioEngine(samplerate=self.samplerate)
        engine.play_voice(buffer_to_play)