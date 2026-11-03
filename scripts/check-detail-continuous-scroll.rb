source = File.read(File.expand_path('../BilibiliLive/Component/Video/DetailScreen.swift', __dir__))
abort 'FAIL: detail must not bind interactive section positions' if source.include?('.scrollPosition(') || source.include?('.scrollTargetLayout(')
abort 'FAIL: explicit reset must retain cover positioning' unless source.include?('proxy.scrollTo("cover", anchor: .top)')
abort 'FAIL: nested focus must center the row in the viewport' unless source.include?('proxy.scrollTo(row, anchor: .center)')
%w[episodes collection related].each do |section|
  abort "FAIL: #{section} focus bypasses row reveal" unless source.include?("reveal(\"#{section}.row\", using: proxy)") && source.include?(".id(\"#{section}.row\")")
end
abort 'FAIL: focus still changes hero layout height' if source.include?('layout.collapsed ? 420 : 1020')
puts 'PASS: detail source contract preserves initial positioning without interactive section snapping'
puts 'NOTE: source contract only; actual remote scrolling requires native UI acceptance'
