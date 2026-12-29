//
// the least vulkan that runs a compute shader of ApilaSpirv: no window, one queue, one allocation.
// the shaders are created like VulkanJai does it (shader objects, the descriptor heap flag, the pointer to the data is push data).
//

#import "Basic";
#import "POSIX";
#import "osor_vulkan";

deviceName: string;
hasFloatImageAddMinMax: bool; // atomics on float images. add, min and max are optional, radv doesnt have them

InitializeGpu :: (deviceIndex: int) {
   library := dlopen("libvulkan.so.1", RTLD_LAZY);
   assert(library != null, "libvulkan.so.1 not found");
   load_vulkan_loader_procedures(library, dlsym);

   application: VkApplicationInfo = .{
      sType = VK_STRUCTURE_TYPE_APPLICATION_INFO,
      apiVersion = VK_MAKE_API_VERSION(0, 1, 4, 0),
   };
   instanceInfo: VkInstanceCreateInfo = .{
      sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
      pApplicationInfo = *application,
   };
   instance: VkInstance;
   Check(vkCreateInstance(*instanceInfo, null, *instance));
   load_vulkan_instance_procedures(instance);

   count: u32;
   Check(vkEnumeratePhysicalDevices(instance, *count, null));
   devices := NewArray(count, VkPhysicalDevice);
   Check(vkEnumeratePhysicalDevices(instance, *count, devices.data));
   assert(deviceIndex < count, "there are % devices", count);
   physicalDevice = devices[deviceIndex];

   properties: VkPhysicalDeviceProperties;
   vkGetPhysicalDeviceProperties(physicalDevice, *properties);
   deviceName = copy_string(to_string(properties.deviceName.data));
   print("device: %\n", deviceName);

   extensions := *u8.[
      "VK_EXT_shader_object\0".data,
      "VK_EXT_descriptor_heap\0".data,
      "VK_KHR_shader_untyped_pointers\0".data,
      "VK_EXT_shader_image_atomic_int64\0".data,
      "VK_EXT_shader_atomic_float\0".data,
      "VK_EXT_shader_atomic_float2\0".data,
   ];

   // these enable what the driver has
   imageInt64: VkPhysicalDeviceShaderImageAtomicInt64FeaturesEXT;
   atomicFloat: VkPhysicalDeviceShaderAtomicFloatFeaturesEXT = .{ pNext = *imageInt64 };
   atomicFloat2: VkPhysicalDeviceShaderAtomicFloat2FeaturesEXT = .{ pNext = *atomicFloat };
   supported: VkPhysicalDeviceFeatures2 = .{ pNext = *atomicFloat2 };
   vkGetPhysicalDeviceFeatures2(physicalDevice, *supported);
   hasFloatImageAddMinMax = atomicFloat.shaderImageFloat32AtomicAdd && atomicFloat2.shaderImageFloat32AtomicMinMax;

   untypedPointers: VkPhysicalDeviceShaderUntypedPointersFeaturesKHR = .{
      sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_UNTYPED_POINTERS_FEATURES_KHR,
      pNext = *atomicFloat2,
      shaderUntypedPointers = 1,
   };
   descriptorHeap: VkPhysicalDeviceDescriptorHeapFeaturesEXT = .{
      sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_DESCRIPTOR_HEAP_FEATURES_EXT,
      pNext = *untypedPointers,
      descriptorHeap = 1,
   };
   shaderObject: VkPhysicalDeviceShaderObjectFeaturesEXT = .{
      sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SHADER_OBJECT_FEATURES_EXT,
      pNext = *descriptorHeap,
      shaderObject = 1,
   };
   vulkan13: VkPhysicalDeviceVulkan13Features = .{
      sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
      pNext = *shaderObject,
      synchronization2 = 1,
      maintenance4 = 1,
      dynamicRendering = 1,
   };
   vulkan12: VkPhysicalDeviceVulkan12Features = .{
      sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES,
      pNext = *vulkan13,
      storageBuffer8BitAccess = 1,
      bufferDeviceAddress = 1,
      scalarBlockLayout = 1,
      shaderInt8 = 1,
      shaderBufferInt64Atomics = 1,
   };
   vulkan11: VkPhysicalDeviceVulkan11Features = .{
      sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
      pNext = *vulkan12,
      storageBuffer16BitAccess = 1,
   };
   features: VkPhysicalDeviceFeatures = .{
      shaderInt64 = 1,
      shaderInt16 = 1,
      shaderFloat64 = 1,
      shaderStorageImageReadWithoutFormat = 1,
      shaderStorageImageWriteWithoutFormat = 1,
   };

   priority: float32 = 1;
   queueInfo: VkDeviceQueueCreateInfo = .{
      sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
      queueFamilyIndex = 0,
      queueCount = 1,
      pQueuePriorities = *priority,
   };
   deviceInfo: VkDeviceCreateInfo = .{
      sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
      pNext = *vulkan11,
      queueCreateInfoCount = 1,
      pQueueCreateInfos = *queueInfo,
      enabledExtensionCount = extensions.count,
      ppEnabledExtensionNames = extensions.data,
      pEnabledFeatures = *features,
   };
   Check(vkCreateDevice(physicalDevice, *deviceInfo, null, *device));
   load_vulkan_device_procedures(device);
   vkGetDeviceQueue(device, 0, 0, *queue);

   poolInfo: VkCommandPoolCreateInfo = .{
      sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
      queueFamilyIndex = 0,
   };
   Check(vkCreateCommandPool(device, *poolInfo, null, *commandPool));

   commandInfo: VkCommandBufferAllocateInfo = .{
      sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
      commandPool = commandPool,
      level = VK_COMMAND_BUFFER_LEVEL_PRIMARY,
      commandBufferCount = 1,
   };
   Check(vkAllocateCommandBuffers(device, *commandInfo, *commandBuffer));

   fenceInfo: VkFenceCreateInfo = .{ sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
   Check(vkCreateFence(device, *fenceInfo, null, *fence));
}

AllocateGpuMemory :: (size: int, isDescriptorHeap := false) -> cpu: *void, gpu: u64 {
   bufferInfo: VkBufferCreateInfo = .{
      sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
      size = xx size,
      usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT,
   };
   if (isDescriptorHeap)  bufferInfo.usage |= VK_BUFFER_USAGE_DESCRIPTOR_HEAP_BIT_EXT;
   buffer: VkBuffer;
   Check(vkCreateBuffer(device, *bufferInfo, null, *buffer));

   requirements: VkMemoryRequirements;
   vkGetBufferMemoryRequirements(device, buffer, *requirements);
   memoryProperties: VkPhysicalDeviceMemoryProperties;
   vkGetPhysicalDeviceMemoryProperties(physicalDevice, *memoryProperties);

   wanted := VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
   type := -1;
   for 0..cast(int) memoryProperties.memoryTypeCount - 1 {
      if ((requirements.memoryTypeBits >> cast(u32) it) & 1) == 0  continue;
      if ((memoryProperties.memoryTypes[it].propertyFlags & wanted) != wanted) continue;
      type = it;
      break;
   }
   assert(type != -1, "no host visible memory");

   flags: VkMemoryAllocateFlagsInfo = .{
      sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_FLAGS_INFO,
      flags = VK_MEMORY_ALLOCATE_DEVICE_ADDRESS_BIT,
   };
   allocateInfo: VkMemoryAllocateInfo = .{
      sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
      pNext = *flags,
      allocationSize = requirements.size,
      memoryTypeIndex = xx type,
   };
   memory: VkDeviceMemory;
   Check(vkAllocateMemory(device, *allocateInfo, null, *memory));
   Check(vkBindBufferMemory(device, buffer, memory, 0));

   cpu: *void;
   Check(vkMapMemory(device, memory, 0, VK_WHOLE_SIZE, 0, *cpu));
   addressInfo: VkBufferDeviceAddressInfo = .{
      sType = VK_STRUCTURE_TYPE_BUFFER_DEVICE_ADDRESS_INFO,
      buffer = buffer,
   };
   return cpu, vkGetBufferDeviceAddress(device, *addressInfo);
}

// one invocation of the shader. false if it didnt finish in time
Run :: (spirv: string, address: u64) -> bool {
   shaderInfo: VkShaderCreateInfoEXT = .{
      sType = VK_STRUCTURE_TYPE_SHADER_CREATE_INFO_EXT,
      flags = VK_SHADER_CREATE_DESCRIPTOR_HEAP_BIT_EXT,
      stage = VK_SHADER_STAGE_COMPUTE_BIT,
      codeType = VK_SHADER_CODE_TYPE_SPIRV_EXT,
      codeSize = xx spirv.count,
      pCode = spirv.data,
      pName = "ApilaCS\0".data,
   };
   shader: VkShaderEXT;
   Check(vkCreateShadersEXT(device, 1, *shaderInfo, null, *shader));
   defer vkDestroyShaderEXT(device, shader, null);

   Check(vkResetCommandPool(device, commandPool, 0));
   beginInfo: VkCommandBufferBeginInfo = .{
      sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
      flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
   };
   Check(vkBeginCommandBuffer(commandBuffer, *beginInfo));

   stage: VkShaderStageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
   vkCmdBindShadersEXT(commandBuffer, 1, *stage, *shader);
   pushData: VkPushDataInfoEXT = .{
      sType = VK_STRUCTURE_TYPE_PUSH_DATA_INFO_EXT,
      data = .{ *address, size_of(u64) },
   };
   vkCmdPushDataEXT(commandBuffer, *pushData);
   if (images.count)  BindImages();
   vkCmdDispatch(commandBuffer, 1, 1, 1);

   barrier: VkMemoryBarrier2 = .{
      sType = VK_STRUCTURE_TYPE_MEMORY_BARRIER_2,
      srcStageMask = VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
      srcAccessMask = VK_ACCESS_2_SHADER_WRITE_BIT,
      dstStageMask = VK_PIPELINE_STAGE_2_HOST_BIT | VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT, // the next stage of an @imagetest reads what this one wrote
      dstAccessMask = VK_ACCESS_2_HOST_READ_BIT | VK_ACCESS_2_SHADER_READ_BIT | VK_ACCESS_2_SHADER_WRITE_BIT,
   };
   dependency: VkDependencyInfo = .{
      sType = VK_STRUCTURE_TYPE_DEPENDENCY_INFO,
      memoryBarrierCount = 1,
      pMemoryBarriers = *barrier,
   };
   vkCmdPipelineBarrier2(commandBuffer, *dependency);
   Check(vkEndCommandBuffer(commandBuffer));

   Check(vkResetFences(device, 1, *fence));
   submit: VkSubmitInfo = .{
      sType = VK_STRUCTURE_TYPE_SUBMIT_INFO,
      commandBufferCount = 1,
      pCommandBuffers = *commandBuffer,
   };
   Check(vkQueueSubmit(queue, 1, *submit, fence));
   return vkWaitForFences(device, 1, *fence, 1, 5_000_000_000) == VK_SUCCESS;
}

// one storage image for each of IMAGE_FORMATS, and the descriptor heap they are in. the index of an image in the heap is its index in IMAGE_FORMATS
CreateImages :: () {
   heapProperties: VkPhysicalDeviceDescriptorHeapPropertiesEXT;
   properties: VkPhysicalDeviceProperties2 = .{ pNext = *heapProperties };
   vkGetPhysicalDeviceProperties2(physicalDevice, *properties);

   Align :: (x: u64, alignment: u64) -> u64 { return (x + alignment - 1) / alignment * alignment; }
   stride := Align(heapProperties.imageDescriptorSize, heapProperties.imageDescriptorAlignment);
   heapReservedSize = heapProperties.minResourceHeapReservedRange; // the driver uses this part of the heap, it is at the end
   heapSize = Align(stride * IMAGE_FORMATS.count + heapReservedSize, heapProperties.resourceHeapAlignment);
   heap, heapGpuAddress := AllocateGpuMemory(xx heapSize, isDescriptorHeap = true);
   heapAddress = heapGpuAddress;
   assert(heapAddress % heapProperties.resourceHeapAlignment == 0);

   for IMAGE_FORMATS {
      imageInfo: VkImageCreateInfo = .{
         imageType = VK_IMAGE_TYPE_2D,
         format = it,
         extent = .{ IMAGE_SIZE, IMAGE_SIZE, 1 },
         mipLevels = 1,
         arrayLayers = 1,
         samples = VK_SAMPLE_COUNT_1_BIT,
         tiling = VK_IMAGE_TILING_OPTIMAL,
         usage = VK_IMAGE_USAGE_STORAGE_BIT,
         initialLayout = VK_IMAGE_LAYOUT_UNDEFINED,
      };
      image: VkImage;
      Check(vkCreateImage(device, *imageInfo, null, *image));
      array_add(*images, image);

      requirements: VkMemoryRequirements;
      vkGetImageMemoryRequirements(device, image, *requirements);
      type: u32 = 0; // any memory type that the image can be in
      while ((requirements.memoryTypeBits >> type) & 1) == 0  type += 1;
      allocateInfo: VkMemoryAllocateInfo = .{ allocationSize = requirements.size, memoryTypeIndex = type };
      memory: VkDeviceMemory;
      Check(vkAllocateMemory(device, *allocateInfo, null, *memory));
      Check(vkBindImageMemory(device, image, memory, 0));

      viewInfo: VkImageViewCreateInfo = .{
         image = image,
         viewType = VK_IMAGE_VIEW_TYPE_2D,
         format = it,
         subresourceRange = .{ VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
      };
      imageDescriptor: VkImageDescriptorInfoEXT = .{ pView = *viewInfo, layout = VK_IMAGE_LAYOUT_GENERAL };
      descriptor: VkResourceDescriptorInfoEXT = .{ type = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE };
      descriptor.data.pImage = *imageDescriptor;
      range: VkHostAddressRangeEXT = .{ address = heap + cast(s64) stride * it_index, size = heapProperties.imageDescriptorSize };
      Check(vkWriteResourceDescriptorsEXT(device, 1, *descriptor, *range));
   }
}

#scope_file

IMAGE_SIZE     :: 64;
IMAGE_FORMATS  :: VkFormat.[ // the indices are in data.jai
   VK_FORMAT_R32_SINT,
   VK_FORMAT_R32_UINT,
   VK_FORMAT_R64_SINT,
   VK_FORMAT_R64_UINT,
   VK_FORMAT_R32_SFLOAT,
   VK_FORMAT_R32G32B32A32_SFLOAT,
   VK_FORMAT_R32G32B32A32_SINT,
   VK_FORMAT_R32G32B32A32_UINT,
   VK_FORMAT_R8G8B8A8_UNORM,
];

images:              [..] VkImage;
imagesHaveLayout:    bool;
heapAddress:         u64;
heapSize:            u64;
heapReservedSize:    u64;

// records the bind of the heap, and the first time the layout of the images
BindImages :: () {
   if !imagesHaveLayout {
      imagesHaveLayout = true;
      for images {
         barrier: VkImageMemoryBarrier2 = .{
            srcStageMask = VK_PIPELINE_STAGE_2_NONE,
            dstStageMask = VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
            dstAccessMask = VK_ACCESS_2_SHADER_READ_BIT | VK_ACCESS_2_SHADER_WRITE_BIT,
            oldLayout = VK_IMAGE_LAYOUT_UNDEFINED,
            newLayout = VK_IMAGE_LAYOUT_GENERAL,
            image = it,
            subresourceRange = .{ VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 },
         };
         dependency: VkDependencyInfo = .{ imageMemoryBarrierCount = 1, pImageMemoryBarriers = *barrier };
         vkCmdPipelineBarrier2(commandBuffer, *dependency);
      }
   }

   bindInfo: VkBindHeapInfoEXT = .{
      heapRange = .{ address = heapAddress, size = heapSize },
      reservedRangeOffset = heapSize - heapReservedSize,
      reservedRangeSize = heapReservedSize,
   };
   vkCmdBindResourceHeapEXT(commandBuffer, *bindInfo);
}

physicalDevice:   VkPhysicalDevice;
device:           VkDevice;
queue:            VkQueue;
commandPool:      VkCommandPool;
commandBuffer:    VkCommandBuffer;
fence:            VkFence;

Check :: (result: VkResult, loc := #caller_location) {
   assert(result == VK_SUCCESS, "vulkan: %", result, loc = loc);
}
