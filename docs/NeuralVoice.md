# Local neural speech for Jobdeck

Kokoro provides eight English voices on Apple silicon. Heart is the default after the pack is installed. Apple voices remain available for all installations and handle Hindi replies. Choosing a voice does not change microphone recognition, wake phrases or the text sent to the answer provider.

## Install once

Use the same standalone CPython 3.11 used to build Jobdeck. From the public repository root, run the following command with an internet connection.

    bash scripts/python.sh macOS/install_voice.py

The installer fetches the full-precision [Kokoro model and voice data](https://github.com/thewh1teagle/kokoro-onnx/releases/tag/model-files-v1.0), checks both SHA-256 digests, installs locked wheels in a private environment, and renders a short test without playback. Allow roughly 500 MiB for the installed pack plus temporary installation space. Keep that Python installation available. The pack stays in ~/.local/share/mac-job-dashboard/voices/kokoro-1 across app replacements. Running the installer again checks an existing installation.

## Choose the voice

1. Open **⌘K → Briefing → Voice**. If you just installed the pack, reopen this panel.
2. Select **Kokoro · Neural**. US voices are Heart, Bella, Michael and Fenrir. UK voices are Emma, Isabella, George and Fable. Try **Preview voice** with speed at 100%, then adjust speed and volume to taste.
3. Enable **Speak answers** for voice questions. The setting also applies to the voice used for manual read-aloud, recaps and enabled startup narration. Those features have their own playback controls.
4. To use an installed Indian English voice or adjust pitch, switch to **Apple voices**. This preserves both sets of voice choices. If a neural reply cannot render, Jobdeck attempts the remaining speech using the saved Apple profile.

## Privacy and troubleshooting

The [Kokoro-82M model](https://huggingface.co/hexgrad/Kokoro-82M) runs through [kokoro-onnx](https://github.com/thewh1teagle/kokoro-onnx). Model assets and third-party packages are downloaded separately under their respective licenses. Speech synthesis runs locally. Only the spoken response enters the worker. The model stays loaded for up to 90 seconds after playback, so subsequent answers can start sooner. Press Stop to cancel pending or playing speech.

If the panel only offers Apple voices, check the pack was installed for this Mac account and run the installer again. For a damaged pack, quit Jobdeck, move just the kokoro-1 directory aside and reinstall it. Leave other Jobdeck data in place. To uninstall the optional engine, choose Apple voices, quit Jobdeck and move only that pack to Trash. Silence during meetings, focus or privacy mode can be intentional.
