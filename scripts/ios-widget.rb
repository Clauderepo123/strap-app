# Adds the home screen widget to the iOS project that Capacitor generates (run from the repository root).
require 'xcodeproj'
require 'fileutils'

FileUtils.mkdir_p('ios/App/WakeWidget')
sources = Dir['ios-widget/*.swift'] + ['plugins/night-sync/ios/Plugin/WidgetShare.swift']
(sources + ['ios-widget/WakeNumbers-Bold.ttf', 'ios-widget/Info.plist']).each { |f| FileUtils.cp(f, 'ios/App/WakeWidget/') }

project = Xcodeproj::Project.open('ios/App/App.xcodeproj')
app = project.targets.find { |t| t.name == 'App' } or abort 'No App target'
abort 'The widget is there already' if project.targets.any? { |t| t.name == 'WakeWidget' }

widget = project.new_target(:app_extension, 'WakeWidget', :ios, '16.0')
group = project.main_group.new_group('WakeWidget', 'WakeWidget')
widget.add_file_references(sources.map { |f| group.new_file(File.basename(f)) })
widget.add_resources([group.new_file('WakeNumbers-Bold.ttf')])
group.new_file('Info.plist')

app.build_configurations.each do |c|
  w = widget.build_configurations.find { |x| x.name == c.name }
  w.build_settings.merge!(
    'PRODUCT_NAME' => 'WakeWidget', 'PRODUCT_BUNDLE_IDENTIFIER' => "#{c.build_settings['PRODUCT_BUNDLE_IDENTIFIER']}.widget",
    'INFOPLIST_FILE' => 'WakeWidget/Info.plist', 'GENERATE_INFOPLIST_FILE' => 'NO', 'SWIFT_VERSION' => '5.0',
    'IPHONEOS_DEPLOYMENT_TARGET' => '16.0', 'TARGETED_DEVICE_FAMILY' => '1,2', 'SKIP_INSTALL' => 'YES', 'APPLICATION_EXTENSION_API_ONLY' => 'YES',
    'MARKETING_VERSION' => c.build_settings['MARKETING_VERSION'] || '1.0', 'CURRENT_PROJECT_VERSION' => c.build_settings['CURRENT_PROJECT_VERSION'] || '1',
    'LD_RUNPATH_SEARCH_PATHS' => ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks'])
end

app.add_dependency(widget)
embed = app.new_copy_files_build_phase('Embed Foundation Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
embed.add_file_reference(widget.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
project.save
puts "Added #{widget.name}: #{widget.build_configurations.first.build_settings['PRODUCT_BUNDLE_IDENTIFIER']}"
