require 'json'
root = File.expand_path('..', __dir__)
catalog = JSON.parse(File.read("#{root}/BilibiliLive/Supporting Files/Localizable.xcstrings"))
abort 'FAIL: expected Simplified Chinese source language' unless catalog['sourceLanguage'] == 'zh-Hans'
catalog['strings'].each do |key, entry|
  abort "FAIL: stale localization key: #{key}" if entry['extractionState'] == 'stale'
  english = entry.dig('localizations', 'en', 'stringUnit')
  abort "FAIL: missing English translation: #{key}" unless english && english['state'] == 'translated' && !english['value'].empty?
  placeholders = /%(?:\d+\$)?(?:lld|ld|@|d|f)/
  abort "FAIL: placeholder mismatch: #{key}" unless key.scan(placeholders).sort == english['value'].scan(placeholders).sort
end
source = File.read("#{root}/BilibiliLive/Module/Personal/SettingsViewController.swift")
source.scan(/(?:title|message): "((?:[^"\\]|\\.)*)"/).flatten.each do |raw|
  next unless raw.match?(/\p{Han}/)
  key = JSON.parse('"' + raw + '"')
  abort "FAIL: settings text missing from catalog: #{key}" unless catalog['strings'].key?(key)
end
abort 'FAIL: dynamic settings labels must use localization keys' unless source.include?('Text(LocalizedStringKey(model.title))') && source.include?('Text(LocalizedStringKey(state.options[index]))')
puts "PASS: #{catalog['strings'].size} translated entries, placeholders and settings text coverage"
