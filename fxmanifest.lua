fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'divine_gyro_grenade'
description 'The Divine Gyroscope Grenade'
version '1.0.0'
dependency '/onesync'

shared_script 'config.lua'
server_script 'server.lua'
client_script 'client.lua'

ui_page 'nui/index.html'

files {
    'stream/divine_gyro.ytyp',
    'nui/index.html',
    'nui/style.css',
    'nui/app.js',
    'nui/audio/bounce_metal.wav',
    'nui/audio/hallelujah_chord.wav',
    'nui/audio/gyro_hum.wav',
    'nui/audio/metal_clank.wav',
    'nui/audio/orbital_detonation.wav'
}

data_file 'DLC_ITYP_REQUEST' 'stream/divine_gyro.ytyp'