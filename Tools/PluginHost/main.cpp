#include <juce_audio_processors/juce_audio_processors.h>
#include <atomic>
#include <sys/mman.h>
#include <fcntl.h>
#include <poll.h>
#include <unistd.h>
#include <thread>

using namespace juce;
namespace {
constexpr int block = 256;
constexpr unsigned capacity = 16384;
struct AudioRing {
    std::atomic<uint32_t> written, processed, ready, latency, workerWaiting, reserved[3];
    float audio[capacity][2];
};
static_assert (offsetof (AudioRing, audio) == 32);
static_assert (std::atomic<uint32_t>::is_always_lock_free);

struct Editor final : DocumentWindow {
    bool closed = false;
    Editor (AudioProcessor& p) : DocumentWindow (p.getName(), Colours::darkgrey, closeButton) {
        setUsingNativeTitleBar (true);
        auto* view = p.createEditorIfNeeded();
        if (!view) view = new GenericAudioProcessorEditor (p);
        setContentOwned (view, true);
        centreWithSize (getWidth(), getHeight());
        setVisible (true);
        Process::makeForegroundProcess();
        toFront (true);
    }
    void closeButtonPressed() override { closed = true; }
};

bool saveState (AudioPluginInstance& plugin, const File& result) {
    MemoryBlock state;
    {
        const ScopedLock lock (plugin.getCallbackLock());
        plugin.getStateInformation (state);
    }
    if (!state.getSize()) return result.create().wasOk();
    return result.replaceWithData (state.getData(), state.getSize());
}

int render (AudioPluginInstance& plugin, File file, pid_t parent) {
    int fd = open (file.getFullPathName().toRawUTF8(), O_RDWR);
    if (fd < 0 || file.getSize() != sizeof (AudioRing)) return 10;
    auto* ring = static_cast<AudioRing*> (mmap (nullptr, sizeof (AudioRing), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0));
    close (fd);
    if (ring == MAP_FAILED) return 11;
    std::atomic<bool> running { true };
    const int stdinFlags = fcntl (STDIN_FILENO, F_GETFL, 0);
    if (stdinFlags >= 0) fcntl (STDIN_FILENO, F_SETFL, stdinFlags | O_NONBLOCK);
    std::thread worker ([&] {
        pthread_set_qos_class_self_np (QOS_CLASS_USER_INTERACTIVE, 0);
        AudioBuffer<float> buffer (2, block);
        MidiBuffer midi;
        unsigned cursor = 0;
        uint8_t drain[64];
        struct pollfd pfd { STDIN_FILENO, POLLIN, 0 };
        ring->latency = plugin.getLatencySamples();
        ring->workerWaiting.store (0, std::memory_order_relaxed);
        ring->ready = 1;
        while (running) {
            auto n = jmin<unsigned> (block, ring->written.load (std::memory_order_acquire) - cursor);
            if (!n) {
                ring->workerWaiting.store (1, std::memory_order_seq_cst);
                if (ring->written.load (std::memory_order_seq_cst) == cursor && running) {
                    poll (&pfd, 1, 50);
                    while (read (STDIN_FILENO, drain, sizeof (drain)) > 0) {}
                }
                ring->workerWaiting.store (0, std::memory_order_relaxed);
                continue;
            }
            buffer.setSize (2, (int) n, false, false, true);
            for (unsigned i = 0; i < n; ++i)
                for (int c = 0; c < 2; ++c)
                    buffer.setSample (c, i, ring->audio[(cursor + i) % capacity][c]);
            midi.clear();
            {
                const ScopedLock lock (plugin.getCallbackLock());
                plugin.processBlock (buffer, midi);
            }
            for (unsigned i = 0; i < n; ++i)
                for (int c = 0; c < 2; ++c) {
                    float value = buffer.getSample (c, i);
                    ring->audio[(cursor + i) % capacity][c] = std::isfinite (value) ? value : 0;
                }
            cursor += n;
            ring->latency = plugin.getLatencySamples();
            ring->processed.store (cursor);
        }
    });
    auto request = file.getSiblingFile ("open");
    auto result = file.getSiblingFile ("result");
    std::unique_ptr<Editor> editor;
    while (getppid() == parent && MessageManager::getInstance()->runDispatchLoopUntil (100)) {
        if (!editor && request.existsAsFile()) {
            editor = std::make_unique<Editor> (plugin);
            if (!request.deleteFile()) std::terminate();
        }
        if (editor && editor->closed) {
            editor.reset();
            if (!saveState (plugin, result)) std::terminate();
        }
    }
    editor.reset();
    running = false;
    worker.join();
    munmap (ring, sizeof (AudioRing));
    return 0;
}
}

int main (int argc, char** argv) {
    if (argc != 4) return 1;
    const auto parent = getppid();
    ScopedJuceInitialiser_GUI init;
    String action (argv[1]), kind (argv[2]);
    File dir (argv[3]);
    auto result = dir.getChildFile ("result");
    std::unique_ptr<AudioPluginFormat> format;
    if (kind == "AU") format.reset (new AudioUnitPluginFormat());
    else if (kind == "VST3") format.reset (new VST3PluginFormat());
    else return 2;
    Array<var> list;
    if (action == "list") {
        for (auto id : format->searchPathsForPlugins (format->getDefaultLocationsToSearch(), true))
            list.add (id);
    } else if (action == "scan") {
        OwnedArray<PluginDescription> types;
        format->findAllTypesForFile (types, dir.getChildFile ("candidate").loadFileAsString());
        for (auto* d : types) {
            if (d->isInstrument || d->numInputChannels < 2 || d->numOutputChannels < 2) continue;
            auto* item = new DynamicObject();
            item->setProperty ("format", kind);
            item->setProperty ("identifier", d->createIdentifierString());
            item->setProperty ("name", d->name);
            item->setProperty ("category", d->category);
            item->setProperty ("manufacturer", d->manufacturerName);
            item->setProperty ("xml", d->createXml()->toString());
            list.add (var (item));
        }
    } else {
        auto xml = parseXML (dir.getChildFile ("plugin"));
        PluginDescription desc;
        if (!xml || !desc.loadFromXml (*xml)) return 3;
        double rate = dir.getChildFile ("rate").loadFileAsString().getDoubleValue();
        String error;
        auto plugin = format->createInstanceFromDescription (desc, rate, block, error);
        if (!plugin) { result.replaceWithText (error); return 4; }
        AudioProcessor::BusesLayout layout;
        layout.inputBuses.add (AudioChannelSet::stereo());
        layout.outputBuses.add (AudioChannelSet::stereo());
        while (layout.inputBuses.size() < plugin->getBusCount (true)) layout.inputBuses.add (AudioChannelSet::disabled());
        while (layout.outputBuses.size() < plugin->getBusCount (false)) layout.outputBuses.add (AudioChannelSet::disabled());
        if (!plugin->setBusesLayout (layout)) return 5;
        MemoryBlock state;
        if (!dir.getChildFile ("state").loadFileAsData (state)) return 6;
        if (state.getSize()) plugin->setStateInformation (state.getData(), (int) state.getSize());
        plugin->setRateAndBufferSizeDetails (rate, block);
        plugin->prepareToPlay (rate, block);
        if (action == "run") return render (*plugin, dir.getChildFile ("ring"), parent);
        if (action == "snapshot") return saveState (*plugin, result) ? 0 : 8;
        if (action != "edit") return 7;
        {
            Editor window (*plugin);
            while (!window.closed && getppid() == parent && MessageManager::getInstance()->runDispatchLoopUntil (30)) {}
        }
        bool saved = saveState (*plugin, result);
        plugin->releaseResources();
        return saved ? 0 : 8;
    }
    return result.replaceWithText (JSON::toString (var (list))) ? 0 : 9;
}
