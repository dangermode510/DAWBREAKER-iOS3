"""The FV4 vocal model's settings (its published config, voc_gabox.yaml), in one place."""
MODEL = dict(dim=384, depth=6, stereo=True, num_stems=1, time_transformer_depth=1, freq_transformer_depth=1,
             num_bands=60, dim_head=64, heads=8, attn_dropout=0.0, ff_dropout=0.0, flash_attn=True,
             dim_freqs_in=1025, sample_rate=44100, stft_n_fft=2048, stft_hop_length=441, stft_win_length=2048,
             stft_normalized=False, mask_estimator_depth=2)
CHUNK = 352800          # 8 s at 44.1 kHz, the model's training / inference chunk
OVERLAP = 8             # each sample is covered by 8 chunks (step = CHUNK // 8)
NFFT, HOP = 2048, 441
