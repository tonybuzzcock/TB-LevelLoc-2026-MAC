// LevelLocClap.h
// The three entry functions clap-wrapper links into every format.

#pragma once

bool tbll_entry_init (const char* pluginPath);
void tbll_entry_deinit();
const void* tbll_entry_get_factory (const char* factoryId);
