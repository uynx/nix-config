import math, os, random, struct, tempfile, unittest
import dictate_stream
from dictate_stream import Segmenter, join_phrases

RATE = 16000


def tone(seconds, amp=4000):
    return b"".join(struct.pack("<h", int(amp * math.sin(i / 5))) for i in range(int(RATE * seconds)))


def quiet(seconds):
    return b"\0\0" * int(RATE * seconds)


def hiss(seconds, amp=35):
    rng = random.Random(1)
    return b"".join(struct.pack("<h", rng.randint(-amp, amp)) for _ in range(int(RATE * seconds)))


def feed_all(seg, audio, chunk=3200):
    out = []
    for i in range(0, len(audio), chunk):
        out += seg.feed(audio[i:i + chunk])
    return out


def seconds(pcm):
    return len(pcm) / 2 / RATE


class Phrases(unittest.TestCase):
    def test_a_pause_ends_a_phrase(self):
        out = feed_all(Segmenter(), tone(1) + quiet(1))
        self.assertEqual(len(out), 1)
        self.assertAlmostEqual(seconds(out[0]), 1.0, delta=0.9)

    def test_a_phrase_is_not_released_until_the_pause(self):
        self.assertEqual(feed_all(Segmenter(), tone(1) + quiet(0.3)), [])

    def test_two_phrases_come_out_in_order(self):
        out = feed_all(Segmenter(), tone(1) + quiet(1) + tone(2) + quiet(1))
        self.assertEqual(len(out), 2)
        self.assertGreater(seconds(out[1]), seconds(out[0]))

    def test_silence_alone_produces_nothing(self):
        seg = Segmenter()
        self.assertEqual(feed_all(seg, quiet(5)), [])
        self.assertEqual(seg.flush(), None)

    def test_flush_returns_a_phrase_still_in_progress(self):
        seg = Segmenter()
        self.assertEqual(feed_all(seg, tone(1)), [])
        self.assertAlmostEqual(seconds(seg.flush()), 1.0, delta=0.4)
        self.assertEqual(seg.flush(), None)

    def test_a_click_shorter_than_a_syllable_is_dropped(self):
        seg = Segmenter()
        self.assertEqual(feed_all(seg, tone(0.06) + quiet(1)), [])
        self.assertEqual(seg.flush(), None)

    def test_a_brief_trailing_fragment_is_dropped(self):
        seg = Segmenter()
        self.assertEqual(feed_all(seg, tone(0.22) + quiet(1)), [])
        self.assertEqual(seg.flush(), None)
        self.assertEqual(len(feed_all(Segmenter(), tone(0.34) + quiet(1))), 1)

    def test_a_short_pause_inside_a_sentence_keeps_it_whole(self):
        out = feed_all(Segmenter(), tone(1) + quiet(0.3) + tone(1) + quiet(1))
        self.assertEqual(len(out), 1)
        self.assertGreater(seconds(out[0]), 2.2)

    def test_start_of_speech_keeps_a_little_lead_in(self):
        out = feed_all(Segmenter(), quiet(1) + tone(1) + quiet(1))
        self.assertGreater(seconds(out[0]), 1.0)

    def test_a_long_run_without_a_pause_is_cut(self):
        out = feed_all(Segmenter(), tone(40))
        self.assertGreaterEqual(len(out), 2)
        self.assertTrue(all(seconds(p) <= 16 for p in out))

    def test_quiet_speech_over_room_noise_is_kept(self):
        out = feed_all(Segmenter(), hiss(2) + tone(3, amp=170) + hiss(2))
        self.assertEqual(len(out), 1)
        self.assertGreater(seconds(out[0]), 3.0)

    def test_a_soft_voice_in_a_silent_room_is_kept(self):
        out = feed_all(Segmenter(), hiss(2, amp=4) + tone(3, amp=50) + hiss(2, amp=4))
        self.assertEqual(len(out), 1)
        self.assertGreater(seconds(out[0]), 3.0)

    def test_room_noise_alone_produces_nothing(self):
        for amp in (4, 35, 80):
            seg = Segmenter()
            self.assertEqual(feed_all(seg, hiss(5, amp)), [])
            self.assertEqual(seg.flush(), None)

    def test_chunks_that_split_a_sample_are_handled(self):
        audio = tone(1) + quiet(1)
        out = feed_all(Segmenter(), audio, chunk=3201)
        self.assertEqual(len(out), 1)


class Joining(unittest.TestCase):
    def test_the_first_phrase_has_no_leading_space_and_later_ones_do(self):
        self.assertEqual(join_phrases(0, "Hello there."), "Hello there.")
        self.assertEqual(join_phrases(1, "How are you?"), " How are you?")

    def test_blank_text_types_nothing(self):
        self.assertEqual(join_phrases(1, "  \n"), "")


class Runner(unittest.TestCase):
    def run_main(self, audio, imtype="exit 2"):
        home = tempfile.mkdtemp()
        bin = os.path.join(home, "bin")
        os.mkdir(bin)
        with open(os.path.join(home, "stream"), "wb") as f:
            f.write(audio)
        stubs = {
            "pw-record": f'echo "$*" > "{home}/pw_args"; cat "{home}/stream"',
            "pw-cli": "true",
            "notify-send": f'echo "$2" >> "{home}/notes"',
            "curl": f'cat >> "{home}/sent"; echo "word"',
            "wtype": f'echo "$*" >> "{home}/wtyped"',
            "ydotool": f'for a; do :; done; printf "[%s]" "$a" >> "{home}/typed"',
            "wl-copy": f'cat > "{home}/clip"',
            "imtype": f'printf "[%s]" "$1" >> "{home}/committed"; {imtype}',
        }
        for name, body in stubs.items():
            path = os.path.join(bin, name)
            with open(path, "w") as f:
                f.write("#!/bin/sh\n" + body + "\n")
            os.chmod(path, 0o755)
        old = (os.environ["PATH"], dictate_stream.PIDFILE, dictate_stream.DEBUG)
        os.environ["PATH"], dictate_stream.PIDFILE = bin + ":" + old[0], os.path.join(home, "pid")
        dictate_stream.DEBUG = os.path.join(home, "no-debug")
        try:
            dictate_stream.main()
        finally:
            os.environ["PATH"], dictate_stream.PIDFILE, dictate_stream.DEBUG = old
        read = lambda n: open(os.path.join(home, n)).read() if os.path.exists(os.path.join(home, n)) else ""
        self.assertIn("--raw", read("pw_args").split(), "without --raw pw-record writes big-endian .au PCM")
        self.assertEqual(read("wtyped"), "", "wtype maps letters onto Tab and Backspace keycodes")
        self.committed = read("committed")
        self.sent = open(os.path.join(home, "sent"), "rb").read() if os.path.exists(os.path.join(home, "sent")) else b""
        return read("typed"), read("clip"), read("notes")

    def test_startup_pop_in_the_first_100ms_is_dropped_before_transcription(self):
        self.run_main(quiet(0.02) + tone(0.08, amp=32000) + quiet(0.1) + tone(1) + quiet(1))
        pcm = self.sent[44:]
        samples = struct.unpack(f"<{len(pcm) // 2}h", pcm)
        self.assertTrue(samples)
        self.assertLessEqual(max(abs(s) for s in samples), 4000)

    def test_every_phrase_in_the_stream_is_typed_in_order(self):
        typed, clip, _ = self.run_main(quiet(1) + tone(1) + quiet(1) + tone(1) + quiet(1))
        self.assertEqual(typed, "[word][ word]")
        self.assertEqual(clip, "word word")

    def test_text_goes_to_the_input_method_so_held_keys_cannot_turn_it_into_shortcuts(self):
        typed, clip, _ = self.run_main(quiet(1) + tone(1) + quiet(1) + tone(1) + quiet(1), imtype="exit 0")
        self.assertEqual((self.committed, typed), ("[word][ word]", ""))
        self.assertEqual(clip, "word word")

    def test_ydotool_types_when_no_text_box_takes_input_method_text(self):
        typed, _, _ = self.run_main(quiet(1) + tone(1) + quiet(1), imtype="exit 2")
        self.assertEqual((self.committed, typed), ("[word]", "[word]"))

    def test_a_stream_with_no_speech_says_so_and_types_nothing(self):
        typed, clip, notes = self.run_main(quiet(3))
        self.assertEqual((typed, clip), ("", ""))
        self.assertIn("No speech detected", notes)


if __name__ == "__main__":
    unittest.main()
