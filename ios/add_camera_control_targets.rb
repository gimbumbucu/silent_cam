require 'xcodeproj'

project_path = File.expand_path('Runner.xcodeproj', __dir__)
project = Xcodeproj::Project.open(project_path)

runner_target = project.targets.find { |t| t.name == 'Runner' }
raise 'Runner target not found' unless runner_target

runner_bundle_id = runner_target.build_configurations.first.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] || 'com.example.silentCam'

def ensure_group(parent, name)
  parent.groups.find { |g| g.display_name == name || g.path == name } || parent.new_group(name, name)
end

def ensure_file_ref(group, filename)
  group.files.find { |f| f.path == filename } || group.new_file(filename)
end

def ensure_profile_config(target, project)
  return if target.build_configurations.any? { |c| c.name == 'Profile' }
  release_cfg = target.build_configurations.find { |c| c.name == 'Release' }
  profile_cfg = project.new(Xcodeproj::Project::Object::XCBuildConfiguration)
  profile_cfg.name = 'Profile'
  profile_cfg.build_settings = release_cfg ? Marshal.load(Marshal.dump(release_cfg.build_settings)) : {}
  target.build_configuration_list.build_configurations << profile_cfg
end

shared_group = ensure_group(project.main_group, 'Shared')
intent_file = ensure_file_ref(shared_group, 'SilentCamCaptureIntent.swift')

unless runner_target.source_build_phase.files_references.include?(intent_file)
  runner_target.source_build_phase.add_file_reference(intent_file)
end

widget_group = ensure_group(project.main_group, 'SilentCamControlWidget')
widget_swift = ensure_file_ref(widget_group, 'SilentCamControlWidget.swift')
ensure_file_ref(widget_group, 'Info.plist')

widget_target = project.targets.find { |t| t.name == 'SilentCamControlWidget' }
unless widget_target
  widget_target = project.new_target(:app_extension, 'SilentCamControlWidget', :ios, '18.0')
  ensure_profile_config(widget_target, project)

  widget_target.source_build_phase.add_file_reference(intent_file)
  widget_target.source_build_phase.add_file_reference(widget_swift)

  widget_target.build_configurations.each do |config|
    config.build_settings['PRODUCT_NAME'] = 'SilentCamControlWidget'
    config.build_settings['PRODUCT_MODULE_NAME'] = 'SilentCamControlWidget'
    config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = "#{runner_bundle_id}.ControlWidget"
    config.build_settings['PRODUCT_BUNDLE_PACKAGE_TYPE'] = 'XPC!'
    config.build_settings['SDKROOT'] = 'iphoneos'
    config.build_settings['INFOPLIST_FILE'] = 'SilentCamControlWidget/Info.plist'
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
    config.build_settings['SWIFT_VERSION'] = '5.0'
    config.build_settings['TARGETED_DEVICE_FAMILY'] = '1,2'
    config.build_settings['MARKETING_VERSION'] = '1.0.0'
    config.build_settings['CURRENT_PROJECT_VERSION'] = '1'
    config.build_settings['GENERATE_INFOPLIST_FILE'] = 'NO'
    config.build_settings['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
    config.build_settings['SKIP_INSTALL'] = 'YES'
    config.build_settings['CLANG_ENABLE_MODULES'] = 'YES'
    config.build_settings['LD_RUNPATH_SEARCH_PATHS'] = [
      '$(inherited)',
      '@executable_path/Frameworks',
      '@executable_path/../../Frameworks'
    ]
  end

  runner_target.add_dependency(widget_target)
  embed_widget_phase = runner_target.copy_files_build_phases.find { |p| p.name == 'Embed Foundation Extensions' } ||
                       runner_target.new_copy_files_build_phase('Embed Foundation Extensions')
  embed_widget_phase.dst_subfolder_spec = '13'
  embed_widget_phase.dst_path = ''
  build_file = embed_widget_phase.add_file_reference(widget_target.product_reference)
  build_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end

capture_group = ensure_group(project.main_group, 'SilentCamCaptureExtension')
capture_swift = ensure_file_ref(capture_group, 'SilentCamCaptureExtension.swift')
ensure_file_ref(capture_group, 'Info.plist')

capture_target = project.targets.find { |t| t.name == 'SilentCamCaptureExtension' }
unless capture_target
  capture_target = project.new_target(:app_extension, 'SilentCamCaptureExtension', :ios, '18.0')
  capture_target.product_type = 'com.apple.product-type.extensionkit-extension'
  ensure_profile_config(capture_target, project)

  capture_target.source_build_phase.add_file_reference(intent_file)
  capture_target.source_build_phase.add_file_reference(capture_swift)

  capture_target.build_configurations.each do |config|
    config.build_settings['PRODUCT_NAME'] = 'SilentCamCaptureExtension'
    config.build_settings['PRODUCT_MODULE_NAME'] = 'SilentCamCaptureExtension'
    config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = "#{runner_bundle_id}.CaptureExtension"
    config.build_settings['PRODUCT_BUNDLE_PACKAGE_TYPE'] = 'XPC!'
    config.build_settings['SDKROOT'] = 'iphoneos'
    config.build_settings['INFOPLIST_FILE'] = 'SilentCamCaptureExtension/Info.plist'
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
    config.build_settings['SWIFT_VERSION'] = '5.0'
    config.build_settings['TARGETED_DEVICE_FAMILY'] = '1,2'
    config.build_settings['MARKETING_VERSION'] = '1.0.0'
    config.build_settings['CURRENT_PROJECT_VERSION'] = '1'
    config.build_settings['GENERATE_INFOPLIST_FILE'] = 'NO'
    config.build_settings['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
    config.build_settings['SKIP_INSTALL'] = 'YES'
    config.build_settings['CLANG_ENABLE_MODULES'] = 'YES'
    config.build_settings['LD_RUNPATH_SEARCH_PATHS'] = [
      '$(inherited)',
      '@executable_path/Frameworks',
      '@executable_path/../../Frameworks'
    ]
  end

  runner_target.add_dependency(capture_target)
  embed_capture_phase = runner_target.copy_files_build_phases.find { |p| p.name == 'Embed ExtensionKit Extensions' } ||
                        runner_target.new_copy_files_build_phase('Embed ExtensionKit Extensions')
  embed_capture_phase.dst_subfolder_spec = '16'
  embed_capture_phase.dst_path = '$(EXTENSIONS_FOLDER_PATH)'
  build_file = embed_capture_phase.add_file_reference(capture_target.product_reference)
  build_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end

embed_phases = runner_target.copy_files_build_phases.select do |p|
  ['Embed Foundation Extensions', 'Embed ExtensionKit Extensions'].include?(p.name)
end
if embed_phases.any?
  embed_phases.each { |phase| runner_target.build_phases.delete(phase) }
  thin_index = runner_target.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
  if thin_index
    embed_phases.reverse.each { |phase| runner_target.build_phases.insert(thin_index, phase) }
  else
    embed_phases.each { |phase| runner_target.build_phases << phase }
  end
end

project.save
puts 'Configured SilentCamControlWidget and SilentCamCaptureExtension targets successfully.'
