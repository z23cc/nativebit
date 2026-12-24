These offline decoder fixtures contain the two stereo PCM16 frames from
`platform/macos/native/tests/test_sound.m` at 48 kHz, padded with zeros to
100 ms (5.1 s for the duration limit). FFmpeg encoded them as MP3, AAC in
M4A, FLAC and Opus in Ogg. The short FLAC checks exact sample values.
