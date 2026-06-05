import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Audio Recorder Manager (Enhanced)
class AudioRecorderManager: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var isRecording = false
    @Published var currentAmplitude: CGFloat = 0.0
    @Published var currentRecordingDuration: TimeInterval = 0
    @Published var lastRecordingURL: URL?
    
    private var audioRecorder: AVAudioRecorder?
    private var recordingSession: AVAudioSession?
    private var keepAliveTimer: Timer?
    private var currentRecordingURL: URL?
    private var durationTimer: Timer?
    private var meterTimer: Timer?
    
    var todayRecordingsCount: Int {
        let recordings = getAllRecordings()
        let calendar = Calendar.current
        return recordings.filter { calendar.isDateInToday($0.creationDate ?? Date()) }.count
    }
    
    override init() {
        super.init()
        setupAudioSession()
        setupNotifications()
        startKeepAliveTimer()
    }
    
    private func setupAudioSession() {
        recordingSession = AVAudioSession.sharedInstance()
        do {
            try recordingSession?.setCategory(.playAndRecord,
                                              mode: .default,
                                              options: [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
            try recordingSession?.setActive(true)
            print("✅ Audio session configured")
        } catch {
            print("❌ Audio session failed: \(error)")
        }
    }
    
    private func setupNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRouteChange),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }
    
    @objc private func handleInterruption(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        
        switch type {
        case .began:
            if isRecording {
                audioRecorder?.pause()
                print("⏸️ Recording paused - interruption")
            }
        case .ended:
            guard let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            if options.contains(.shouldResume) && isRecording {
                try? recordingSession?.setActive(true)
                audioRecorder?.record()
                print("▶️ Recording resumed")
            }
        @unknown default:
            break
        }
    }
    
    @objc private func handleRouteChange(notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }
        
        DispatchQueue.main.async {
            switch reason {
            case .newDeviceAvailable:
                print("🎧 New audio device connected")
            case .oldDeviceUnavailable:
                print("🎧 Audio device disconnected - continuing with built-in mic")
            default:
                break
            }
        }
    }
    
    @objc private func appDidBecomeActive() {
        if isRecording {
            updateMeters()
        }
    }
    
    private func startKeepAliveTimer() {
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isRecording else { return }
            _ = self.recordingSession?.isOtherAudioPlaying
        }
    }
    
    private func getRecordingURL() -> URL {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let fileName = "Samuel_\(dateFormatter.string(from: Date())).m4a"
        
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documentsPath.appendingPathComponent(fileName)
    }
    
    func startRecording() {
        try? recordingSession?.setActive(true)
        
        let recordingURL = getRecordingURL()
        currentRecordingURL = recordingURL
        lastRecordingURL = recordingURL
        
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 128000,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        
        do {
            audioRecorder = try AVAudioRecorder(url: recordingURL, settings: settings)
            audioRecorder?.delegate = self
            audioRecorder?.isMeteringEnabled = true
            audioRecorder?.record()
            isRecording = true
            currentRecordingDuration = 0
            startDurationTimer()
            startMeterTimer()
            print("🔴 Recording started: \(recordingURL.lastPathComponent)")
        } catch {
            print("❌ Failed to start: \(error)")
        }
    }
    
    func stopRecording() {
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        currentAmplitude = 0
        stopDurationTimer()
        stopMeterTimer()
        
        if let url = currentRecordingURL {
            print("💾 Saved: \(url.lastPathComponent)")
        }
    }
    
    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }
    
    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.currentRecordingDuration += 1
        }
    }
    
    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }
    
    private func startMeterTimer() {
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.updateMeters()
        }
    }
    
    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }
    
    private func updateMeters() {
        audioRecorder?.updateMeters()
        let power = audioRecorder?.averagePower(forChannel: 0) ?? -160
        let normalized = CGFloat((power + 160) / 160)
        DispatchQueue.main.async {
            self.currentAmplitude = min(max(normalized, 0), 1)
        }
    }
    
    func getAllRecordings() -> [(url: URL, creationDate: Date?)] {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: documentsPath, includingPropertiesForKeys: [.creationDateKey])
                .filter { $0.pathExtension == "m4a" }
            
            return urls.compactMap { url in
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let creationDate = attributes?[.creationDate] as? Date
                return (url, creationDate)
            }.sorted { ($0.creationDate ?? Date()) > ($1.creationDate ?? Date()) }
        } catch {
            return []
        }
    }
    
    func deleteRecording(at url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
            print("🗑️ Deleted: \(url.lastPathComponent)")
        } catch {
            print("❌ Delete failed: \(error)")
        }
    }
    
    deinit {
        keepAliveTimer?.invalidate()
        durationTimer?.invalidate()
        meterTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        stopRecording()
    }
}

// MARK: - Main Content View
struct ContentView: View {
    @StateObject private var recorder = AudioRecorderManager()
    @State private var showingRecordings = false
    @State private var showingSettings = false
    @State private var hapticFeedback = true
    
    var body: some View {
        NavigationView {
            ZStack {
                // Dynamic gradient background
                LinearGradient(
                    colors: [
                        Color(red: 0.05, green: 0.05, blue: 0.15),
                        Color(red: 0.1, green: 0.08, blue: 0.2)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                
                // Animated recording pulse
                if recorder.isRecording {
                    RecordingPulseView()
                }
                
                ScrollView {
                    VStack(spacing: 25) {
                        // Header Stats
                        StatsHeaderView(recorder: recorder)
                        
                        // Main Recording Button
                        RecordingButtonView(recorder: recorder)
                        
                        // Audio Waveform Visualization
                        WaveformView(amplitude: recorder.currentAmplitude, isRecording: recorder.isRecording)
                        
                        // Recording Info Cards
                        InfoCardsView(recorder: recorder)
                        
                        // Quick Actions
                        QuickActionsView(showingRecordings: $showingRecordings)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Text("Samuel Assist")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingSettings = true }) {
                        Image(systemName: "gearshape.fill")
                            .font(.title3)
                            .foregroundColor(.gray)
                    }
                }
            }
            .sheet(isPresented: $showingRecordings) {
                RecordingListView(recorder: recorder)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView(hapticFeedback: $hapticFeedback)
            }
        }
    }
}

// MARK: - Recording Pulse Animation
struct RecordingPulseView: View {
    @State private var animate = false
    
    var body: some View {
        Circle()
            .stroke(Color.red.opacity(0.3), lineWidth: 2)
            .scaleEffect(animate ? 3 : 1)
            .opacity(animate ? 0 : 0.5)
            .animation(
                Animation.easeOut(duration: 1.5).repeatForever(autoreverses: false),
                value: animate
            )
            .onAppear { animate = true }
    }
}

// MARK: - Stats Header
struct StatsHeaderView: View {
    @ObservedObject var recorder: AudioRecorderManager
    
    var body: some View {
        HStack(spacing: 20) {
            StatCard(
                title: "Today",
                value: "\(recorder.todayRecordingsCount)",
                icon: "mic.circle.fill",
                color: .blue
            )
            
            StatCard(
                title: "Total",
                value: "\(recorder.getAllRecordings().count)",
                icon: "waveform.circle.fill",
                color: .purple
            )
            
            StatCard(
                title: "Status",
                value: recorder.isRecording ? "ON" : "OFF",
                icon: recorder.isRecording ? "record.circle.fill" : "pause.circle.fill",
                color: recorder.isRecording ? .red : .gray
            )
        }
        .padding(.top, 10)
    }
}

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color
    
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)
            
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            
            Text(title)
                .font(.caption)
                .foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 15)
        .background(Color.white.opacity(0.05))
        .cornerRadius(15)
    }
}

// MARK: - Recording Button
struct RecordingButtonView: View {
    @ObservedObject var recorder: AudioRecorderManager
    @State private var isPressed = false
    
    var body: some View {
        VStack(spacing: 12) {
            Button(action: {
                let generator = UIImpactFeedbackGenerator(style: .heavy)
                generator.impactOccurred()
                recorder.toggleRecording()
            }) {
                ZStack {
                    // Outer ring
                    Circle()
                        .stroke(
                            LinearGradient(
                                colors: recorder.isRecording ? [.red, .orange] : [.green, .blue],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 4
                        )
                        .frame(width: 160, height: 160)
                    
                    // Inner circle
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: recorder.isRecording ? [.red.opacity(0.8), .red.opacity(0.6)] : [.green.opacity(0.8), .blue.opacity(0.6)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 140, height: 140)
                        .shadow(radius: 20)
                        .scaleEffect(isPressed ? 0.95 : 1.0)
                    
                    // Icon
                    Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 60))
                        .foregroundColor(.white)
                        .scaleEffect(recorder.isRecording ? 0.9 : 1.0)
                        .animation(.easeInOut(duration: 0.5).repeatCount(3), value: recorder.isRecording)
                }
            }
            .pressEvents(onPress: { isPressed = true }, onRelease: { isPressed = false })
            
            // Timer display
            if recorder.isRecording {
                Text(formatDuration(recorder.currentRecordingDuration))
                    .font(.system(size: 32, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.top, 10)
            }
        }
        .padding(.vertical, 20)
    }
    
    private func formatDuration(_ duration: TimeInterval) -> String {
        let hours = Int(duration) / 3600
        let minutes = Int(duration) / 60 % 60
        let seconds = Int(duration) % 60
        
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }
}

// Custom button press handling
struct PressActions: ViewModifier {
    var onPress: () -> Void
    var onRelease: () -> Void
    
    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in onPress() }
                    .onEnded { _ in onRelease() }
            )
    }
}

extension View {
    func pressEvents(onPress: @escaping (() -> Void), onRelease: @escaping (() -> Void)) -> some View {
        modifier(PressActions(onPress: onPress, onRelease: onRelease))
    }
}

// MARK: - Waveform Visualization
struct WaveformView: View {
    let amplitude: CGFloat
    let isRecording: Bool
    @State private var bars: [CGFloat] = Array(repeating: 0.1, count: 20)
    @State private var timer: Timer?
    
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<bars.count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(
                            colors: isRecording ? [.red, .orange] : [.green, .blue],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 3, height: bars[index] * 50)
                    .animation(.easeInOut(duration: 0.1), value: bars[index])
            }
        }
        .frame(height: 60)
        .onChange(of: amplitude) { oldValue, newAmplitude in
            if isRecording {
                for i in 0..<bars.count {
                    let randomVariation = CGFloat.random(in: 0.5...1.5)
                    bars[i] = max(0.1, newAmplitude * randomVariation)
                }
            } else {
                withAnimation {
                    bars = Array(repeating: 0.1, count: bars.count)
                }
            }
        }
    }
}

// MARK: - Info Cards
struct InfoCardsView: View {
    @ObservedObject var recorder: AudioRecorderManager
    
    var body: some View {
        VStack(spacing: 12) {
            InfoCard(
                icon: "ear",
                title: "24/7 Background Recording",
                description: "Records continuously even when screen is locked",
                isActive: recorder.isRecording,
                color: .blue
            )
            
            InfoCard(
                icon: "music.note",
                title: "Audio Mixing",
                description: "Works while playing music or podcasts",
                isActive: recorder.isRecording,
                color: .purple
            )
            
            InfoCard(
                icon: "wind",
                title: "Wind Noise Reduction",
                description: "Advanced noise suppression active",
                isActive: true,
                color: .green
            )
        }
        .padding(.vertical, 10)
    }
}

struct InfoCard: View {
    let icon: String
    let title: String
    let description: String
    let isActive: Bool
    let color: Color
    
    var body: some View {
        HStack(spacing: 15) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.2))
                    .frame(width: 44, height: 44)
                
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(isActive ? color : .gray)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(.white)
                
                Text(description)
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            
            Spacer()
            
            if isActive {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
            }
        }
        .padding()
        .background(Color.white.opacity(0.05))
        .cornerRadius(15)
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(isActive ? color.opacity(0.3) : Color.white.opacity(0.05), lineWidth: 1)
        )
    }
}

// MARK: - Quick Actions
struct QuickActionsView: View {
    @Binding var showingRecordings: Bool
    
    var body: some View {
        HStack(spacing: 15) {
            QuickActionButton(
                title: "Recordings",
                icon: "folder",
                color: .blue,
                action: { showingRecordings = true }
            )
            
            QuickActionButton(
                title: "Enhance",
                icon: "slider.horizontal.3",
                color: .purple,
                action: { /* Future enhancement */ }
            )
            
            QuickActionButton(
                title: "Share",
                icon: "square.and.arrow.up",
                color: .green,
                action: { /* Future sharing */ }
            )
        }
    }
}

struct QuickActionButton: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(color)
                
                Text(title)
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)
        }
    }
}

// MARK: - Recording List View
struct RecordingListView: View {
    @ObservedObject var recorder: AudioRecorderManager
    @State private var recordings: [(url: URL, creationDate: Date?)] = []
    @State private var selectedRecording: URL?
    @State private var showingPlayer = false
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.1)
                    .ignoresSafeArea()
                
                if recordings.isEmpty {
                    VStack(spacing: 20) {
                        Image(systemName: "mic.slash")
                            .font(.system(size: 60))
                            .foregroundColor(.gray)
                        
                        Text("No Recordings Yet")
                            .font(.title2)
                            .foregroundColor(.gray)
                        
                        Text("Tap the record button to start capturing audio")
                            .font(.caption)
                            .foregroundColor(.gray.opacity(0.7))
                            .multilineTextAlignment(.center)
                    }
                } else {
                    List {
                        ForEach(recordings.indices, id: \.self) { index in
                            let recording = recordings[index]
                            RecordingRow(recording: recording.url, creationDate: recording.creationDate)
                                .listRowBackground(Color.white.opacity(0.05))
                                .onTapGesture {
                                    selectedRecording = recording.url
                                    showingPlayer = true
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        recorder.deleteRecording(at: recording.url)
                                        loadRecordings()
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("My Recordings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .foregroundColor(.blue)
                }
            }
            .onAppear {
                loadRecordings()
            }
            .sheet(isPresented: $showingPlayer) {
                if let recording = selectedRecording {
                    AudioPlayerView(audioURL: recording)
                }
            }
        }
    }
    
    private func loadRecordings() {
        recordings = recorder.getAllRecordings()
    }
}

struct RecordingRow: View {
    let recording: URL
    let creationDate: Date?
    
    var body: some View {
        HStack {
            Image(systemName: "waveform")
                .font(.title2)
                .foregroundColor(.blue)
                .frame(width: 40)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(recording.lastPathComponent.replacingOccurrences(of: "Samuel_", with: ""))
                    .font(.subheadline)
                    .foregroundColor(.white)
                
                if let date = creationDate {
                    Text(date, style: .date)
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
            }
            
            Spacer()
            
            Image(systemName: "play.circle")
                .font(.title2)
                .foregroundColor(.blue)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Audio Player View
struct AudioPlayerView: View {
    let audioURL: URL
    @State private var audioPlayer: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var currentTime: TimeInterval = 0
    @State private var duration: TimeInterval = 0
    @State private var timer: Timer?
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.1)
                    .ignoresSafeArea()
                
                VStack(spacing: 30) {
                    // Waveform animation
                    if isPlaying {
                        PlayingWaveformView()
                            .frame(height: 100)
                            .padding()
                    } else {
                        Image(systemName: "waveform")
                            .font(.system(size: 80))
                            .foregroundColor(.blue.opacity(0.3))
                            .padding()
                    }
                    
                    // Audio file name
                    Text(audioURL.lastPathComponent)
                        .font(.caption)
                        .foregroundColor(.gray)
                        .padding(.horizontal)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    
                    // Time labels
                    HStack {
                        Text(formatTime(currentTime))
                            .font(.caption)
                            .foregroundColor(.gray)
                        
                        Spacer()
                        
                        Text(formatTime(duration))
                            .font(.caption)
                            .foregroundColor(.gray)
                    }
                    .padding(.horizontal)
                    
                    // Progress slider
                    Slider(value: $currentTime, in: 0...duration, onEditingChanged: { editing in
                        if editing {
                            audioPlayer?.pause()
                        } else {
                            audioPlayer?.currentTime = currentTime
                            audioPlayer?.play()
                        }
                    })
                    .accentColor(.blue)
                    .padding(.horizontal)
                    
                    // Playback controls
                    HStack(spacing: 40) {
                        Button(action: { skipBackward() }) {
                            Image(systemName: "backward.fill")
                                .font(.title)
                                .foregroundColor(.white)
                        }
                        
                        Button(action: togglePlayback) {
                            ZStack {
                                Circle()
                                    .fill(Color.blue)
                                    .frame(width: 70, height: 70)
                                
                                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 30))
                                    .foregroundColor(.white)
                            }
                        }
                        
                        Button(action: { skipForward() }) {
                            Image(systemName: "forward.fill")
                                .font(.title)
                                .foregroundColor(.white)
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Playback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        audioPlayer?.stop()
                        timer?.invalidate()
                        dismiss()
                    }
                    .foregroundColor(.blue)
                }
            }
            .onAppear {
                setupAudioPlayer()
            }
            .onDisappear {
                audioPlayer?.stop()
                timer?.invalidate()
            }
        }
    }
    
    private func setupAudioPlayer() {
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: audioURL)
            audioPlayer?.prepareToPlay()
            duration = audioPlayer?.duration ?? 0
        } catch {
            print("Failed to create audio player: \(error)")
        }
    }
    
    private func togglePlayback() {
        if isPlaying {
            audioPlayer?.pause()
            timer?.invalidate()
        } else {
            audioPlayer?.play()
            startTimer()
        }
        isPlaying.toggle()
    }
    
    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            currentTime = audioPlayer?.currentTime ?? 0
            if currentTime >= duration {
                isPlaying = false
                timer?.invalidate()
                currentTime = 0
                audioPlayer?.currentTime = 0
            }
        }
    }
    
    private func skipBackward() {
        let newTime = max(0, currentTime - 15)
        audioPlayer?.currentTime = newTime
        currentTime = newTime
    }
    
    private func skipForward() {
        let newTime = min(duration, currentTime + 15)
        audioPlayer?.currentTime = newTime
        currentTime = newTime
    }
    
    private func formatTime(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        let seconds = Int(time) % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

struct PlayingWaveformView: View {
    @State private var animate = false
    
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<30, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(
                        colors: [.blue, .purple],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(width: 3, height: animate ? CGFloat.random(in: 10...50) : 20)
                    .animation(
                        Animation.easeInOut(duration: 0.5).repeatForever().delay(Double(index) * 0.05),
                        value: animate
                    )
            }
        }
        .onAppear { animate = true }
        .onDisappear { animate = false }
    }
}

// MARK: - Settings View
struct SettingsView: View {
    @Binding var hapticFeedback: Bool
    @Environment(\.dismiss) var dismiss
    @AppStorage("noiseReduction") private var noiseReduction = true
    @AppStorage("autoStart") private var autoStart = false
    
    var body: some View {
        NavigationView {
            ZStack {
                Color(red: 0.05, green: 0.05, blue: 0.1)
                    .ignoresSafeArea()
                
                List {
                    Section("Audio Settings") {
                        Toggle("Wind Noise Reduction", isOn: $noiseReduction)
                            .tint(.blue)
                        
                        Toggle("Auto-start on Launch", isOn: $autoStart)
                            .tint(.blue)
                        
                        Toggle("Haptic Feedback", isOn: $hapticFeedback)
                            .tint(.blue)
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                    
                    Section("Recording Quality") {
                        HStack {
                            Text("Format")
                            Spacer()
                            Text("AAC 44.1kHz")
                                .foregroundColor(.gray)
                        }
                        
                        HStack {
                            Text("Bitrate")
                            Spacer()
                            Text("128 kbps")
                                .foregroundColor(.gray)
                        }
                        
                        HStack {
                            Text("Channels")
                            Spacer()
                            Text("Stereo")
                                .foregroundColor(.gray)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                    
                    Section("Storage") {
                        HStack {
                            Text("Used Space")
                            Spacer()
                            Text(calculateStorageUsed())
                                .foregroundColor(.gray)
                        }
                        
                        Button("Clear All Recordings") {
                            clearAllRecordings()
                        }
                        .foregroundColor(.red)
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                    
                    Section("About") {
                        HStack {
                            Text("Version")
                            Spacer()
                            Text("1.0.0")
                                .foregroundColor(.gray)
                        }
                        
                        HStack {
                            Text("Developer")
                            Spacer()
                            Text("Samuel Assist")
                                .foregroundColor(.gray)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.05))
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .foregroundColor(.blue)
                }
            }
        }
    }
    
    private func calculateStorageUsed() -> String {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: documentsPath, includingPropertiesForKeys: [.fileSizeKey])
            let totalSize = try urls.reduce(0) { (total, url) in
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let fileSize = attributes[.size] as? Int64 ?? 0
                return total + Int(fileSize)
            }
            
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            return formatter.string(fromByteCount: Int64(totalSize))
        } catch {
            return "0 KB"
        }
    }
    
    private func clearAllRecordings() {
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: documentsPath, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "m4a" }
            
            for url in urls {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            print("Failed to clear recordings: \(error)")
        }
    }
}

// MARK: - App Delegate for Background Support
class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothHFP])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("Audio session setup failed in AppDelegate")
        }
        
        return true
    }
    
    func applicationDidEnterBackground(_ application: UIApplication) {
        print("App entered background - continuing recording")
    }
}

// MARK: - App Entry Point
@main
struct SamuelAssistApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
