import AVFoundation
var seen = Set<String>()
for v in AVSpeechSynthesisVoice.speechVoices() where v.language.hasPrefix("en") && !v.identifier.contains("siri") { let n = String(v.name.split(separator: " ")[0]); if seen.insert(n).inserted { print(n + "\t" + v.identifier) } }
