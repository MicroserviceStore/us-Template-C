#***************************************************************************
# 
# Microservice (uService) Make file
#
#***************************************************************************

# We support only GCC for now
TOOLCHAIN=GCC

#***************************************************************************
# Includes
#***************************************************************************

ifdef CONFIG
	include Configurations/$(CONFIG).config
	include Environment/Toolchain/$(TOOLCHAIN)/toolchain.mk
	include Environment/CPU/$(uSERVICE_CPU_CORE)/uServicePackage/Toolchain/$(TOOLCHAIN)/flags.mk
endif

#***************************************************************************
# Defines
#***************************************************************************
uSERVICE_PACKAGE_PATH := Environment/CPU/$(uSERVICE_CPU_CORE)/uServicePackage
OUTPUT_PATH:=Output/$(uSERVICE_CPU_CORE)/$(TOOLCHAIN)
OUTPUT_IMAGE:=$(OUTPUT_PATH)/Image
OUTPUT_IMAGE_DETAILS:=$(OUTPUT_PATH)/ImageDetails
USERLIB_LINKER_NAME:=uS-$(uSERVICE_UID)UserLib_$(TOOLCHAIN)
USERLIB_NAME:=lib$(USERLIB_LINKER_NAME).a
OUTPUT_USERLIB_PATH:=$(OUTPUT_PATH)/UserLib
OUTPUT_MSSTOREPACK_FOLDER:=MicroserviceStorePackage
OUTPUT_TESTAPPPACK_FOLDER:=VendorImagePackage
OUTPUT_MSSTOREPACK_PATH:=$(OUTPUT_PATH)/$(OUTPUT_MSSTOREPACK_FOLDER)
OUTPUT_TESTAPPPACK_PATH:=$(OUTPUT_PATH)/$(OUTPUT_TESTAPPPACK_FOLDER)
MICROSERVICE_ATTRIBUTES_PATH:=$(OUTPUT_PATH)/MicroserviceAttributes.json
TESTAPP_ATTRIBUTES_PATH:=$(OUTPUT_PATH)/ImageAttributes.json
EXTERNAL_LIBS_DIR = Libs
EXTERNAL_LIBS_MANIFEST = $(EXTERNAL_LIBS_DIR)/libraries.txt

SIM_TIMEOUT     ?= 1

# Only what's *additional* to the normal CFLAGS/LD_FLAGS for this build kind
SIM_SOURCE_FILES := Environment/CPU/x86/uServicePackage/Simulation/Linux/SysCallSimulator.c
SIM_INCLUDE_DIRS := -IEnvironment/Simulator

SIM_CFLAGS := -O0 -g -pthread $(SIM_INCLUDE_DIRS) 
SIM_LD_FLAGS := -lpthread
SIM_LOG_PATH := $(OUTPUT_PATH)/logs

TESTAPP_SIM_SOURCE_FILES := \
	Environment/Simulator/Windows/UserAppSimulator/UserAppSimulator/main.c \
	$(SIM_SOURCE_FILES)

#***************************************************************************
# Default values for optional defines
#***************************************************************************
uSERVICE_VERSION_STR ?= 0.1.0
CPU_MEM_RANGES_NEEDS_EXP_ROUNDING ?= 1
uSERVICE_GCC_LD_PATH ?= $(uSERVICE_PACKAGE_PATH)/Toolchain/$(TOOLCHAIN)/microservice_template.ld
# CPU package hook - collects CPU-toolchain specific rules (e.g. toolchain.sh postbuild).
uSERVICE_TOOLCHAIN_SH ?= $(uSERVICE_PACKAGE_PATH)/Toolchain/$(TOOLCHAIN)/toolchain.sh

#***************************************************************************
# Build Objects
#***************************************************************************
ASM_FILES := \
	$(uSERVICE_PACKAGE_PATH)/Toolchain/$(TOOLCHAIN)/vectors.s

SOURCE_FILES := \
	$(uSERVICE_SOURCE_FILES)

INCLUDE_DIRS := \
	-I$(uSERVICE_PACKAGE_PATH)/Include \
	-I$(uSERVICE_PACKAGE_PATH)/Include/SysCall \
	-I$(uSERVICE_PACKAGE_PATH)/Include/uService \
	-IConfigurations \
	-IInclude/AIGenerated \
	-ILibs \
	$(uSERVICE_INCLUDE_DIRS)

CFLAGS := \
	$(CPU_CFLAGS) \
	$(uSERVICE_CFLAGS) \
	-DUSERVICE_NAME=\"$(uSERVICE_NAME)\" \
	-DUSERVICE_NAME_NONSTR=$(uSERVICE_NAME) \
	-DUSERVICE_UID=\"$(uSERVICE_UID)\" \
	-DUSERVICE_PUBLIC_HEADER=\"us-$(uSERVICE_NAME).h\" \
	-DUSERVICE_INTERNAL_HEADER=\"us-$(uSERVICE_NAME)_Internal.h\" \
	-DUSERVICE_VERSION_STR=\"$(uSERVICE_VERSION_STR)\"

ifeq ($(AIGENERATED),1)
    CFLAGS += -DUS_AI_GENERATED=1
endif

LD_FLAGS := \
	$(CPU_LDFLAGS) \
	$(uSERVICE_LDFLAGS)

# First link reserves this stack so the image links before the depth is known.
# The depth itself comes from the compiler call graph, not from this size.
STACK_PROBE_SIZE := 65536
STACK_DIR := $(OUTPUT_PATH)/stack
# Simulator only. The test application calculates its own stack.
CONFIG_STACK_SIZE := $(if $(uSERVICE_MAINSTACK_SIZE),$(uSERVICE_MAINSTACK_SIZE),$(STACK_PROBE_SIZE))
STACK_TESTAPP_DIR := $(OUTPUT_PATH)/stack-testapp
MS_LINK_LIBS := -L"$(uSERVICE_PACKAGE_PATH)" -lMSRuntime_GCC
TESTAPP_LINK_LIBS := -L"$(OUTPUT_USERLIB_PATH)" -l$(USERLIB_LINKER_NAME) $(MS_LINK_LIBS) -Wl,--no-whole-archive

# $(1) measurement directory
# $(2) sources that are linked
# $(3) sources measured only (already provided by a library)
# $(4) assembly files
# $(5) config stack size, empty when unset
# $(6) libraries after -T
# $(7) elf path
# $(8) file that stores the chosen size, empty to skip
define link_with_stack
	mkdir -p $(1); \
	set -e; \
	idx=0; \
	objs=; \
	for src in $(2); do \
		idx=$$((idx + 1)); \
		obj=$(1)/$$idx.o; \
		$(CC) $(CFLAGS) $(INCLUDE_DIRS) -fstack-usage -fcallgraph-info=su -c $$src -o $$obj; \
		objs="$$objs $$obj"; \
	done; \
	for src in $(3); do \
		idx=$$((idx + 1)); \
		$(CC) $(CFLAGS) $(INCLUDE_DIRS) -fstack-usage -fcallgraph-info=su -c $$src -o $(1)/$$idx.o; \
	done; \
	$(CC) $(CFLAGS) $$objs $(4) $(LD_FLAGS) -Wl,-defsym=MICROSERVICE_MAINSTACK_SIZE=$(STACK_PROBE_SIZE) -T $(uSERVICE_GCC_LD_PATH) $(6) -o $(1)/probe.elf; \
	DEPTH=$$(python Environment/Toolchain/GCC/stackdepth.py $(1)/*.ci); \
	if [ "$$DEPTH" = "UNBOUNDED" ] || [ "$$DEPTH" = "FAIL" ] || [ -z "$$DEPTH" ]; then \
		echo -e "$(PRINT_WARNING) Stack depth could not be calculated, using $(STACK_PROBE_SIZE)$(PRINT_RESET)"; \
		FINAL=$(STACK_PROBE_SIZE); \
		if [ -n "$(5)" ]; then \
			USER_STACK=$$(( $(5) )); \
			if [ $$USER_STACK -gt $$FINAL ]; then \
				FINAL=$$USER_STACK; \
			fi; \
		fi; \
	else \
		ROUNDED=$$(( ($$DEPTH + 511) / 256 * 256 )); \
		if [ $$ROUNDED -eq 0 ]; then ROUNDED=256; fi; \
		FINAL=$$ROUNDED; \
		if [ -n "$(5)" ]; then \
			USER_STACK=$$(( $(5) )); \
			if [ $$USER_STACK -gt $$ROUNDED ]; then \
				FINAL=$$USER_STACK; \
				echo "    Stack Size ($$USER_STACK) overwritten by the config. (Calculated : $$ROUNDED)"; \
			elif [ $$USER_STACK -lt $$ROUNDED ]; then \
				echo -e "$(PRINT_WARNING) User Stack Size is less than the estimated stack$(PRINT_RESET)"; \
			fi; \
		fi; \
	fi; \
	echo "    Main Stack Size : $$FINAL"; \
	if [ -n "$(8)" ]; then echo $$FINAL > "$(8)"; fi; \
	$(CC) $(CFLAGS) $$objs $(4) $(LD_FLAGS) -Wl,-defsym=MICROSERVICE_MAINSTACK_SIZE=$$FINAL -T $(uSERVICE_GCC_LD_PATH) $(6) -Xlinker -Map=$(7).map -o $(7); \
	"$(uSERVICE_TOOLCHAIN_SH)" postbuild "$(7)"
endef

SOURCE_FILES_USERLIB := \
	Source/UserLib/UserLib.c

INCLUDE_DIRS_USERLIB := \
	$(INCLUDE_DIRS)

CFLAGS_USERLIB := \
	$(CFLAGS)

#***************************************************************************
# Rules
#***************************************************************************
.PHONY: all package microservice userlib output output_userlib unittest init_repo simulator simulator_ms simulator_testapp simulator_run

all: microservice userlib

microservice: $(uSERVICE_UID).elf
$(uSERVICE_UID).elf: output
	@echo -e "\nBuilding" $(uSERVICE_NAME) "Microservice..."
	@echo -e "---------------------------------------------"
	
	@$(call link_with_stack,$(STACK_DIR),$(SOURCE_FILES),,$(ASM_FILES),$(uSERVICE_MAINSTACK_SIZE),$(MS_LINK_LIBS),$(OUTPUT_PATH)/$@,$(OUTPUT_PATH)/stack.size)
	@echo -e "---------------------------------------------"
	@$(SZ) $(OUTPUT_PATH)/$@
	@echo -e "\n$(PRINT_OK)Build Completed...$(PRINT_RESET)"

### Helper Outputs
	@$(OD) -D $(OUTPUT_PATH)/$@ > $(OUTPUT_IMAGE_DETAILS)/$(patsubst %.elf,%.objdump,$@)
	@$(OC) -S $(OUTPUT_PATH)/$@ -O binary $(OUTPUT_IMAGE)/$(patsubst %.elf,%.bin,$@)
	@$(OC) -S $(OUTPUT_PATH)/$@ -O ihex $(OUTPUT_IMAGE)/$(patsubst %.elf,%.hex,$@)
	@$(SZ) $(OUTPUT_PATH)/$@ > $(OUTPUT_IMAGE_DETAILS)/$(patsubst %.elf,%.size,$@)
	@$(NM) -S --size-sort $(OUTPUT_PATH)/$@ > $(OUTPUT_IMAGE_DETAILS)/$(patsubst %.elf,%.map,$@)
	@$(NM) -n -l -C $(OUTPUT_PATH)/$@ > $(OUTPUT_IMAGE_DETAILS)/$(patsubst %.elf,%.sym,$@)

### Create the Microservice Attributes File
	@rm -rf $(MICROSERVICE_ATTRIBUTES_PATH)
	@echo -e "{\n\t\"Name\":\"$(uSERVICE_NAME)\",\n\t\"UID\":\"$(uSERVICE_UID)\",\n\t\"Version\":\"$(uSERVICE_VERSION_STR)\"," > $(MICROSERVICE_ATTRIBUTES_PATH)

	@STACK_SIZE=$$(cat $(OUTPUT_PATH)/stack.size); \
	CODE_SIZE=$$($(SZ) $(OUTPUT_PATH)/$@ | tail -n1 | awk '{print $$1 + $$2 + 256}'); \
	RAM_SIZE=$$($(SZ) $(OUTPUT_PATH)/$@ | tail -n1 | awk '{print $$2 + $$3}'); \
	if [ "$(CPU_MEM_RANGES_NEEDS_EXP_ROUNDING)" = "1" ]; then \
		CODE_CAP=1; while [ $$CODE_CAP -lt $$CODE_SIZE ]; do CODE_CAP=$$(($$CODE_CAP * 2)); done; \
		RAM_CAP=1; while [ $$RAM_CAP -lt $$RAM_SIZE ]; do RAM_CAP=$$(($$RAM_CAP * 2)); done; \
	else \
		CODE_CAP=$$(( ( ($$CODE_SIZE + 31) / 32 ) * 32 )); \
		RAM_CAP=$$(( ( ($$RAM_SIZE + 31) / 32 ) * 32 )); \
	fi; \
	echo -e "\t\"CodeSize\": $$CODE_SIZE," >> $(MICROSERVICE_ATTRIBUTES_PATH); \
	echo -e "\t\"RAMSize\": $$RAM_SIZE," >> $(MICROSERVICE_ATTRIBUTES_PATH); \
	echo -e "\t\"CodeCapacity\": $$CODE_CAP," >> $(MICROSERVICE_ATTRIBUTES_PATH); \
	echo -e "\t\"RAMCapacity\": $$RAM_CAP," >> $(MICROSERVICE_ATTRIBUTES_PATH); \
	echo -e "\t\"StackSize\": $$STACK_SIZE" >> $(MICROSERVICE_ATTRIBUTES_PATH); \
	echo -e "}" >> $(MICROSERVICE_ATTRIBUTES_PATH)

$(USERLIB_NAME): output_userlib
	@$(CC) $(CFLAGS_USERLIB) $(INCLUDE_DIRS_USERLIB) -c $(SOURCE_FILES_USERLIB) && $(AR) rcs $(OUTPUT_USERLIB_PATH)/$@ *.o && rm -f *.o
	@cp Include/us-$(uSERVICE_NAME).h $(OUTPUT_USERLIB_PATH)/
	@echo -e "\n$(PRINT_OK)User Package Generation Completed...$(PRINT_RESET)"

userlib: $(USERLIB_NAME)

output:
	@mkdir -p $(OUTPUT_PATH)
	@mkdir -p $(OUTPUT_IMAGE)
	@mkdir -p $(OUTPUT_IMAGE_DETAILS)
	@mkdir -p $(OUTPUT_USERLIB_PATH)

output_userlib:
	@mkdir -p $(OUTPUT_PATH)
	@mkdir -p $(OUTPUT_USERLIB_PATH)

output_msstorepackage:
	@mkdir -p $(OUTPUT_PATH)
	@mkdir -p $(OUTPUT_MSSTOREPACK_PATH)
	@mkdir -p $(OUTPUT_TESTAPPPACK_PATH)

clean:
	@rm -rf $(OUTPUT_PATH)

package: output_msstorepackage all $(uSERVICE_UID)_VendorImage.elf check_zip
	@cp $(OUTPUT_IMAGE)/$(uSERVICE_UID).bin $(OUTPUT_MSSTOREPACK_PATH)/
	@cp $(OUTPUT_IMAGE)/$(uSERVICE_UID)_VendorImage.bin $(OUTPUT_MSSTOREPACK_PATH)/
	@cp -r $(OUTPUT_USERLIB_PATH)/ $(OUTPUT_MSSTOREPACK_PATH)/
	@cp $(MICROSERVICE_ATTRIBUTES_PATH) $(OUTPUT_MSSTOREPACK_PATH)/
	@cp $(TESTAPP_ATTRIBUTES_PATH) $(OUTPUT_MSSTOREPACK_PATH)/
	@cd $(OUTPUT_PATH) && zip -rq MSStore_$(uSERVICE_UID)_$(uSERVICE_VERSION_STR).zip $(OUTPUT_MSSTOREPACK_FOLDER)
	@echo -e "\n$(PRINT_OK)Microservice Store Package Generation Completed...$(PRINT_RESET)"
	@cp $(OUTPUT_IMAGE)/$(uSERVICE_UID)_VendorImage.bin $(OUTPUT_TESTAPPPACK_PATH)/
	@cp $(TESTAPP_ATTRIBUTES_PATH) $(OUTPUT_TESTAPPPACK_PATH)/
	@cd $(OUTPUT_PATH) && zip -rq TestApp_$(uSERVICE_UID)_$(uSERVICE_VERSION_STR).zip $(OUTPUT_TESTAPPPACK_FOLDER)
	@echo -e "\n$(PRINT_OK)Test App Package Generation Completed...$(PRINT_RESET)"

TESTAPP_ASM_FILES := \
	$(uSERVICE_PACKAGE_PATH)/Toolchain/$(TOOLCHAIN)/vectors.s
TESTAPP_SOURCE_FILES := \
	Environment/Simulator/Windows/UserAppSimulator/UserAppSimulator/main.c

testapp: output_msstorepackage all $(uSERVICE_UID)_VendorImage.elf
$(uSERVICE_UID)_VendorImage.elf: output $(USERLIB_NAME)
	@echo -e "\nBuilding" $(uSERVICE_NAME) " Test Application..."
	@echo -e "---------------------------------------------"
	@$(call link_with_stack,$(STACK_TESTAPP_DIR),$(TESTAPP_SOURCE_FILES),$(SOURCE_FILES_USERLIB),$(TESTAPP_ASM_FILES),$(uSERVICE_TESTAPP_MAINSTACK_SIZE),$(TESTAPP_LINK_LIBS),$(OUTPUT_PATH)/$@,)
	@echo -e "---------------------------------------------"
	@$(SZ) $(OUTPUT_PATH)/$@
	@$(OD) -D $(OUTPUT_PATH)/$@ > $(OUTPUT_IMAGE_DETAILS)/$(patsubst %.elf,%.objdump,$@)
	@$(OC) -S $(OUTPUT_PATH)/$@ -O binary $(OUTPUT_IMAGE)/$(patsubst %.elf,%.bin,$@)

	@RAM_SIZE=$$($(SZ) $(OUTPUT_PATH)/$@ | tail -n1 | awk '{print $$2 + $$3}'); \
	if [ "$(CPU_MEM_RANGES_NEEDS_EXP_ROUNDING)" = "1" ]; then \
		RAM_CAP=1; while [ $$RAM_CAP -lt $$RAM_SIZE ]; do RAM_CAP=$$(($$RAM_CAP * 2)); done; \
	else \
		RAM_CAP=$$(( ( ($$RAM_SIZE + 31) / 32 ) * 32 )); \
	fi;

### Create the Test App Attributes File
	@rm -rf $(TESTAPP_ATTRIBUTES_PATH)
	@echo -e "{\n\t\"Name\":\"TestApp\",\n\t\"Version\":\"$(uSERVICE_VERSION_STR)\"," > $(TESTAPP_ATTRIBUTES_PATH)

	@CODE_SIZE=$$($(SZ) $(OUTPUT_PATH)/$@ | tail -n1 | awk '{print $$1 + $$2 + 256}'); \
	RAM_SIZE=$$($(SZ) $(OUTPUT_PATH)/$@ | tail -n1 | awk '{print $$2 + $$3}'); \
	if [ "$(CPU_MEM_RANGES_NEEDS_EXP_ROUNDING)" = "1" ]; then \
		CODE_CAP=1; while [ $$CODE_CAP -lt $$CODE_SIZE ]; do CODE_CAP=$$(($$CODE_CAP * 2)); done; \
		RAM_CAP=1; while [ $$RAM_CAP -lt $$RAM_SIZE ]; do RAM_CAP=$$(($$RAM_CAP * 2)); done; \
	else \
		CODE_CAP=$$(( ( ($$CODE_SIZE + 31) / 32 ) * 32 )); \
		RAM_CAP=$$(( ( ($$RAM_SIZE + 31) / 32 ) * 32 )); \
	fi; \
	echo -e "\t\"CodeCapacity\": $$CODE_CAP," >> $(TESTAPP_ATTRIBUTES_PATH); \
	echo -e "\t\"RAMCapacity\": $$RAM_CAP" >> $(TESTAPP_ATTRIBUTES_PATH); \
	echo -e "}" >> $(TESTAPP_ATTRIBUTES_PATH)
	
	@echo -e "\n$(PRINT_OK)Build Completed...$(PRINT_RESET)"
	@echo -e "---------------------------------------------"	

unittest:
	@make -f Environment/Test/UnitTests/execute_unittest.mk $(uSERVICE_NAME) AIGENERATED=$(AIGENERATED) $(SILENCE)

simulator: output userlib simulator_ms simulator_testapp simulator_run

simulator_ms: output
	@mkdir -p $(SIM_LOG_PATH)
	@$(CC) $(CFLAGS) $(SIM_CFLAGS) -DSIM_EXEC_INDEX=0 -DSIM_CPUCORE_NAME=\"x86\" \
		$(SOURCE_FILES) $(SIM_SOURCE_FILES) $(INCLUDE_DIRS) $(LD_FLAGS) \
		-Wl,-defsym=MICROSERVICE_MAINSTACK_SIZE=$(CONFIG_STACK_SIZE) $(SIM_LD_FLAGS) \
		-o $(OUTPUT_PATH)/$(uSERVICE_UID)_sim

simulator_testapp: output userlib
	@$(CC) $(CFLAGS) $(SIM_CFLAGS) -DSIM_EXEC_INDEX=1 -DSIM_CPUCORE_NAME=\"x86\" \
		$(TESTAPP_SIM_SOURCE_FILES) $(INCLUDE_DIRS) $(LD_FLAGS) \
		-Wl,-defsym=MICROSERVICE_MAINSTACK_SIZE=$(CONFIG_STACK_SIZE) $(SIM_LD_FLAGS) \
		-L$(OUTPUT_USERLIB_PATH) -l$(USERLIB_LINKER_NAME) \
		-o $(OUTPUT_PATH)/$(uSERVICE_UID)_TestApp_sim

simulator_run:
	@echo -e "\nRunning simulator (timeout $(SIM_TIMEOUT)s)...\n"
	@echo -e "========================================\n"
	@( \
		$(OUTPUT_PATH)/$(uSERVICE_UID)_sim & MS_PID=$$!; \
		$(OUTPUT_PATH)/$(uSERVICE_UID)_TestApp_sim & TA_PID=$$!; \
		( sleep $(SIM_TIMEOUT); \
		  kill -0 $$MS_PID 2>/dev/null && kill -TERM $$MS_PID; \
		  kill -0 $$TA_PID 2>/dev/null && kill -TERM $$TA_PID \
		) & WATCHDOG=$$!; \
		\
		wait $$TA_PID 2>/dev/null; \
		\
		kill -0 $$MS_PID 2>/dev/null && kill -TERM $$MS_PID; \
		sleep 0.2; \
		kill -0 $$MS_PID 2>/dev/null && kill -KILL $$MS_PID; \
		wait $$MS_PID 2>/dev/null; \
		\
		kill $$WATCHDOG 2>/dev/null; wait $$WATCHDOG 2>/dev/null; \
		echo "========================================"; \
		echo "Simulator run complete."; \
	)

init_repo:
	@mkdir -p $(EXTERNAL_LIBS_DIR)
	@echo "Downloading required libraries..."
	@while IFS=',' read -r url sha || [ -n "$$url" ]; do \
		url=$$(echo $$url | tr -d '\r'); \
		sha=$$(echo $$sha | tr -d '\r'); \
		[[ "$$url" =~ ^#.* ]] || [[ -z "$$url" ]] && continue; \
		repo_name=$$(basename $$url .git); \
		echo ""; \
		echo "------------------------------------"; \
		echo "Checking $$repo_name (SHA: $$sha)..."; \
		if [ ! -d "$(EXTERNAL_LIBS_DIR)/$$repo_name" ]; then \
			echo ""; \
			git clone $$url $(EXTERNAL_LIBS_DIR)/$$repo_name; \
		fi; \
		(cd $(EXTERNAL_LIBS_DIR)/$$repo_name && git fetch origin && git checkout -q $$sha); \
	done < $(EXTERNAL_LIBS_MANIFEST); \
	echo ""; \
	echo "------------------------------------"; \
	echo ""; \
	echo "Done"; \
	echo ""; \
