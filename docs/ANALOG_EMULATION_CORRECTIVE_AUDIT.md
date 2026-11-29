# Analog emulation audit — corrective pass

This change addresses verified source discrepancies, not a claim of hardware-identical audio. 
Reference: UA SSL 4000 E and LA-2A manuals; SSL 4K E user guide. 
https://help.uaudio.com/hc/en-us/articles/30847477384212-SSL-4000-E-Channel-Strip-Manual
https://help.uaudio.com/hc/en-us/articles/19378009641748-LA-2A-Tube-Compressor-Manual
https://support.solidstatelogic.com/hc/en-gb/articles/14959276554525-SSL-4K-E-Channel-Strip-Plug-in-User-Guide

## Scope and checks

- Console E: ratio, threshold, release; F. ATK; automatic makeup only. Legacy fixed attack, manual makeup and auto-release removed from the stock insert's controls and mapping. Shared strip DSP and unrelated routing unchanged. Verify physical touch areas, no baked-in extra knob, normal/fast transient behavior, bypass unity, independent gate and EQ. Existing saved parameter positions may change; test new projects.
- OPTO (LA-2A): one common dB/percentage VU scale; GR moves left from 0 VU, output +4 / +10 use -18 / -12 dBFS RMS references. Needle driven by coil voltage rather than averaging angles; zero peak reduction drives no new optical attenuation. Retain independent gain, feedback optical memory and coloration. The T4 time constants need measurement before retuning.
- TRIPWIRE (dbx 160): accept mono left/right external key, release borrowed buffer pointers after render, retain existing self-key fallback when unpatched. Verify stereo and mono key, no stale key, hard-knee RMS behavior, ratio and lamps.
- FLASHPOINT (1176): verify four ratio modes, all-buttons response, attack/release direction and time range, GR / +4 / +8 / OFF meter, independent output.
- MAIN CHARGE (SSL bus): verify stepped ratio, timing, auto-release, gain reduction and bypass, stereo linking.
- RED LINE (Focusrite Red 3): verify compressor/limiter independence, soft-knee curve, meter reference and makeup; confirm variant-specific limits against manual.
- Vintage tube EQ: measure low boost/cut interaction, high boost bandwidth and attenuation, insertion response and harmonics.
- Vintage graphic EQ: measure every band at boost/cut, Q interaction, flat response, headroom.
- Vintage console EQ: measure each band, shelves/bells, filters and stepped controls.
- Optional 500 rack emulations: use existing module-wide measurement suite; do not assume shared models are identical to independent stock effects.

## Regression gates (not yet executed on this commit)

Run tools/consoleeface/check.sh, tools/vintagecomp/check.sh, tools/vintageeq/check.sh, tools/emulation/check.sh on supported Swift build host. Compare existing results against the published references and document deviations. Test all at 44.1/48/96 kHz, 64/128/256 frames, automation and bypass, silence and overload, CPU and allocations. Use device listening and hardware or authorized reference-plugin A/B before making sonic-equivalence claims. No new algorithms, buffering, or routing outside the named fixes. Faceplate patches and meter artwork require iPad visual QA.

## Follow-up corrections

All five standalone vintage compressors now reset their meter motion and partial sample accumulators consistently. VCA also clears stale lamps/key status and has a right-only mono key regression. Vintage Tube EQ meters rectify each stereo channel before summing, avoiding false silence with opposite-polarity signals. Added a common-format finite-output/latency test matrix for all five compressors and all three vintage EQs. Graphic EQ retains its existing compensated oversampling latency; no unverified transfer-function changes were made. Test execution and faceplate/device QA remain open.
