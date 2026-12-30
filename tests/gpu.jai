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
      shaderIntegerDotProduct = 1,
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
      imageCubeArray = 1,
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

AllocateGpuMemory :: (size: int, isDescriptorHeap := false) -> cpu: *void, gpu: u64, VkBuffer {
   bufferInfo: VkBufferCreateInfo = .{
      sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
      size = xx size,
      usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_SHADER_DEVICE_ADDRESS_BIT | VK_BUFFER_USAGE_TRANSFER_SRC_BIT,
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
   return cpu, vkGetBufferDeviceAddress(device, *addressInfo), buffer;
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

   BeginCommands();

   stage: VkShaderStageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
   vkCmdBindShadersEXT(commandBuffer, 1, *stage, *shader);
   pushData: VkPushDataInfoEXT = .{
      sType = VK_STRUCTURE_TYPE_PUSH_DATA_INFO_EXT,
      data = .{ *address, size_of(u64) },
   };
   vkCmdPushDataEXT(commandBuffer, *pushData);
   if (resourceHeap.size)  BindHeaps();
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
   return SubmitCommands();
}

// what the @imagetest cases use, their indices in the heaps are in data.jai:
//    one storage image for each of IMAGE_FORMATS. the ones of SAMPLED_FORMATS are sampled images too, those are the last in the heap
//    the depth image, once for each of DEPTH_VIEWS. depths is what is in it: x first, then y, then the layer
//    for each of KIND_IMAGES an R32_SINT storage image, and an R32G32B32A32_SFLOAT one as a storage image and as a sampled image
//    a sampler that compares, the result is 1 if reference < depth, and one that doesnt
CreateImages :: (depths: [] float32) {
   heapProperties: VkPhysicalDeviceDescriptorHeapPropertiesEXT;
   properties: VkPhysicalDeviceProperties2 = .{ pNext = *heapProperties };
   vkGetPhysicalDeviceProperties2(physicalDevice, *properties);
   {
      using heapProperties;
      resourceHeap = CreateHeap(IMAGE_FORMATS.count + DEPTH_VIEWS.count + KIND_IMAGES.count * 3 + SAMPLED_FORMATS.count, imageDescriptorSize, imageDescriptorAlignment, resourceHeapAlignment, minResourceHeapReservedRange);
      samplerHeap  = CreateHeap(2, samplerDescriptorSize, samplerDescriptorAlignment, samplerHeapAlignment, minSamplerHeapReservedRange);
   }

   BeginCommands();

   for IMAGE_FORMATS {
      isSampled, sampledIndex := array_find(SAMPLED_FORMATS, it);
      image := CreateImage(it, VK_IMAGE_TYPE_2D, .{ IMAGE_SIZE, IMAGE_SIZE, 1 }, 1, ifx isSampled then VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_SAMPLED_BIT else VK_IMAGE_USAGE_STORAGE_BIT);
      ChangeLayout(image, VK_IMAGE_ASPECT_COLOR_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL);
      WriteImageDescriptor(it_index, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, image, it, VK_IMAGE_VIEW_TYPE_2D, VK_IMAGE_ASPECT_COLOR_BIT, 1);
      if (isSampled) WriteImageDescriptor(IMAGE_FORMATS.count + DEPTH_VIEWS.count + KIND_IMAGES.count * 3 + sampledIndex, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, image, it, VK_IMAGE_VIEW_TYPE_2D, VK_IMAGE_ASPECT_COLOR_BIT, 1);
   }

   // the depth image. a cube map is 6 layers, there are two of them
   {
      assert(depths.count == IMAGE_SIZE * IMAGE_SIZE * 12, "depths.count: %", depths.count);
      upload, gpuAddress, buffer := AllocateGpuMemory(depths.count * size_of(float32));
      memcpy(upload, depths.data, depths.count * size_of(float32));

      image := CreateImage(VK_FORMAT_D32_SFLOAT, VK_IMAGE_TYPE_2D, .{ IMAGE_SIZE, IMAGE_SIZE, 1 }, 12, VK_IMAGE_USAGE_SAMPLED_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT, VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT);
      ChangeLayout(image, VK_IMAGE_ASPECT_DEPTH_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);
      region: VkBufferImageCopy = .{
         imageSubresource = .{ VK_IMAGE_ASPECT_DEPTH_BIT, 0, 0, 12 },
         imageExtent = .{ IMAGE_SIZE, IMAGE_SIZE, 1 },
      };
      vkCmdCopyBufferToImage(commandBuffer, buffer, image, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, *region);
      ChangeLayout(image, VK_IMAGE_ASPECT_DEPTH_BIT, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL);

      for DEPTH_VIEWS {
         layers: u32 = 6;
         if (it == VK_IMAGE_VIEW_TYPE_2D)          layers = 1;
         if (it == VK_IMAGE_VIEW_TYPE_CUBE_ARRAY)  layers = 12;
         WriteImageDescriptor(IMAGE_FORMATS.count + it_index, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, image, VK_FORMAT_D32_SFLOAT, it, VK_IMAGE_ASPECT_DEPTH_BIT, layers);
      }
   }

   for kind: KIND_IMAGES {
      index := IMAGE_FORMATS.count + DEPTH_VIEWS.count + it_index * 3;
      integers := CreateImage(VK_FORMAT_R32_SINT, kind.type, kind.extent, kind.layers, VK_IMAGE_USAGE_STORAGE_BIT);
      floats   := CreateImage(VK_FORMAT_R32G32B32A32_SFLOAT, kind.type, kind.extent, kind.layers, VK_IMAGE_USAGE_STORAGE_BIT | VK_IMAGE_USAGE_SAMPLED_BIT);
      ChangeLayout(integers, VK_IMAGE_ASPECT_COLOR_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL);
      ChangeLayout(floats,   VK_IMAGE_ASPECT_COLOR_BIT, VK_IMAGE_LAYOUT_UNDEFINED, VK_IMAGE_LAYOUT_GENERAL);
      WriteImageDescriptor(index,     VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, integers, VK_FORMAT_R32_SINT,            kind.viewType, VK_IMAGE_ASPECT_COLOR_BIT, kind.layers);
      WriteImageDescriptor(index + 1, VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, floats,   VK_FORMAT_R32G32B32A32_SFLOAT, kind.viewType, VK_IMAGE_ASPECT_COLOR_BIT, kind.layers);
      WriteImageDescriptor(index + 2, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE, floats,   VK_FORMAT_R32G32B32A32_SFLOAT, kind.viewType, VK_IMAGE_ASPECT_COLOR_BIT, kind.layers);
   }

   ok := SubmitCommands();
   assert(ok, "the images are not initialized, the gpu didnt finish");

   samplerInfo: VkSamplerCreateInfo = .{
      magFilter = VK_FILTER_NEAREST,
      minFilter = VK_FILTER_NEAREST,
      addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
      addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
      addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
      compareEnable = 1,
      compareOp = VK_COMPARE_OP_LESS,
   };
   range := GetDescriptor(samplerHeap, 0);
   Check(vkWriteSamplerDescriptorsEXT(device, 1, *samplerInfo, *range));

   samplerInfo.compareEnable = 0;
   range = GetDescriptor(samplerHeap, 1);
   Check(vkWriteSamplerDescriptorsEXT(device, 1, *samplerInfo, *range));
}

#scope_file

IMAGE_SIZE     :: 64;
IMAGE_FORMATS  :: VkFormat.[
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

// the sizes are all different, so a size that is in the wrong order is wrong
SAMPLED_FORMATS :: VkFormat.[VK_FORMAT_R32G32B32A32_SINT, VK_FORMAT_R32G32B32A32_UINT];

KindImage :: struct { type: VkImageType; viewType: VkImageViewType; extent: VkExtent3D; layers: u32; }
KIND_IMAGES    :: KindImage.[
   .{ VK_IMAGE_TYPE_1D, VK_IMAGE_VIEW_TYPE_1D,       .{ 100, 1, 1 },  1 },
   .{ VK_IMAGE_TYPE_3D, VK_IMAGE_VIEW_TYPE_3D,       .{ 32, 16, 8 },  1 },
   .{ VK_IMAGE_TYPE_2D, VK_IMAGE_VIEW_TYPE_2D_ARRAY, .{ 32, 16, 1 },  5 },
];

DEPTH_VIEWS    :: VkImageViewType.[VK_IMAGE_VIEW_TYPE_2D, VK_IMAGE_VIEW_TYPE_2D_ARRAY, VK_IMAGE_VIEW_TYPE_CUBE, VK_IMAGE_VIEW_TYPE_CUBE_ARRAY];

DescriptorHeap :: struct {
   cpu:              *void;
   gpu:              u64;
   size:             u64;
   reservedSize:     u64; // the driver uses this part of the heap, it is at the end
   descriptorSize:   u64;
   stride:           u64;
}

resourceHeap:  DescriptorHeap;
samplerHeap:   DescriptorHeap;

CreateHeap :: (count: int, descriptorSize: u64, descriptorAlignment: u64, heapAlignment: u64, reservedSize: u64) -> DescriptorHeap {
   Align :: (x: u64, alignment: u64) -> u64 { return (x + alignment - 1) / alignment * alignment; }

   heap: DescriptorHeap;
   heap.descriptorSize = descriptorSize;
   heap.stride = Align(descriptorSize, descriptorAlignment);
   heap.reservedSize = reservedSize;
   heap.size = Align(heap.stride * cast(u64) count + reservedSize, heapAlignment);
   heap.cpu, heap.gpu = AllocateGpuMemory(xx heap.size, isDescriptorHeap = true);
   assert(heap.gpu % heapAlignment == 0);
   return heap;
}

GetDescriptor :: (heap: DescriptorHeap, index: int) -> VkHostAddressRangeEXT {
   return .{ address = heap.cpu + cast(s64) heap.stride * index, size = heap.descriptorSize };
}

BindHeaps :: () {
   BindInfo :: (heap: DescriptorHeap) -> VkBindHeapInfoEXT {
      return .{
         heapRange = .{ address = heap.gpu, size = heap.size },
         reservedRangeOffset = heap.size - heap.reservedSize,
         reservedRangeSize = heap.reservedSize,
      };
   }

   resources := BindInfo(resourceHeap);
   samplers  := BindInfo(samplerHeap);
   vkCmdBindResourceHeapEXT(commandBuffer, *resources);
   vkCmdBindSamplerHeapEXT(commandBuffer, *samplers);
}

CreateImage :: (format: VkFormat, type: VkImageType, extent: VkExtent3D, layers: u32, usage: VkImageUsageFlagBits, flags: VkImageCreateFlagBits = 0) -> VkImage {
   imageInfo: VkImageCreateInfo = .{
      flags = flags,
      imageType = type,
      format = format,
      extent = extent,
      mipLevels = 1,
      arrayLayers = layers,
      samples = VK_SAMPLE_COUNT_1_BIT,
      tiling = VK_IMAGE_TILING_OPTIMAL,
      usage = usage,
      initialLayout = VK_IMAGE_LAYOUT_UNDEFINED,
   };
   image: VkImage;
   Check(vkCreateImage(device, *imageInfo, null, *image));

   requirements: VkMemoryRequirements;
   vkGetImageMemoryRequirements(device, image, *requirements);
   memoryType: u32 = 0; // any memory type that the image can be in
   while ((requirements.memoryTypeBits >> memoryType) & 1) == 0  memoryType += 1;
   allocateInfo: VkMemoryAllocateInfo = .{ allocationSize = requirements.size, memoryTypeIndex = memoryType };
   memory: VkDeviceMemory;
   Check(vkAllocateMemory(device, *allocateInfo, null, *memory));
   Check(vkBindImageMemory(device, image, memory, 0));
   return image;
}

WriteImageDescriptor :: (index: int, type: VkDescriptorType, image: VkImage, format: VkFormat, viewType: VkImageViewType, aspect: VkImageAspectFlagBits, layers: u32) {
   viewInfo: VkImageViewCreateInfo = .{
      image = image,
      viewType = viewType,
      format = format,
      subresourceRange = .{ aspect, 0, 1, 0, layers },
   };
   imageDescriptor: VkImageDescriptorInfoEXT = .{ pView = *viewInfo, layout = VK_IMAGE_LAYOUT_GENERAL };
   descriptor: VkResourceDescriptorInfoEXT = .{ type = type };
   descriptor.data.pImage = *imageDescriptor;
   range := GetDescriptor(resourceHeap, index);
   Check(vkWriteResourceDescriptorsEXT(device, 1, *descriptor, *range));
}

ChangeLayout :: (image: VkImage, aspect: VkImageAspectFlagBits, from: VkImageLayout, to: VkImageLayout) {
   barrier: VkImageMemoryBarrier2 = .{
      srcStageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
      srcAccessMask = VK_ACCESS_2_MEMORY_WRITE_BIT,
      dstStageMask = VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
      dstAccessMask = VK_ACCESS_2_MEMORY_READ_BIT | VK_ACCESS_2_MEMORY_WRITE_BIT,
      oldLayout = from,
      newLayout = to,
      image = image,
      subresourceRange = .{ aspect, 0, 1, 0, VK_REMAINING_ARRAY_LAYERS },
   };
   dependency: VkDependencyInfo = .{ imageMemoryBarrierCount = 1, pImageMemoryBarriers = *barrier };
   vkCmdPipelineBarrier2(commandBuffer, *dependency);
}

BeginCommands :: () {
   Check(vkResetCommandPool(device, commandPool, 0));
   beginInfo: VkCommandBufferBeginInfo = .{
      sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,
      flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,
   };
   Check(vkBeginCommandBuffer(commandBuffer, *beginInfo));
}

// waits for them. false if they didnt finish in time
SubmitCommands :: () -> bool {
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

physicalDevice:   VkPhysicalDevice;
device:           VkDevice;
queue:            VkQueue;
commandPool:      VkCommandPool;
commandBuffer:    VkCommandBuffer;
fence:            VkFence;

Check :: (result: VkResult, loc := #caller_location) {
   assert(result == VK_SUCCESS, "vulkan: %", result, loc = loc);
}
