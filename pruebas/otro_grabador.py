"""Windows: records what the PC plays with PyAudioWPatch while the app plays a tone. A reference for `--cli test-sound`."""
import subprocess, sys, time
import numpy as np, pyaudiowpatch as pa

with pa.PyAudio() as p:
    d = p.get_default_wasapi_loopback()
    hz, ch, got = int(d["defaultSampleRate"]), d["maxInputChannels"], []
    def cb(data, *_):
        got.append(np.frombuffer(data, np.float32)); return None, pa.paContinue
    with p.open(format=pa.paFloat32, channels=ch, rate=hz, input=True, input_device_index=d["index"], frames_per_buffer=480, stream_callback=cb):
        t = subprocess.Popen([sys.argv[1], "--cli", "test-tone"]); time.sleep(5); t.wait(10)
    x = np.concatenate(got) if got else np.zeros(1)
    print(f"  other recorder: {d['name']}, {len(got)} blocks, peak {np.abs(x).max():.4f}, tone exit {t.returncode}")
    sys.exit(0 if np.abs(x).max() > 0.01 else 3)     # 3: this card gives no loopback to anyone
