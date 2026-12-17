if(hybrid){
                System.loadLibrary("gate");
                int fd=expiry(deadline);
                if(fd<0){mark("timer_error");close();return;}
                timer=ParcelFileDescriptor.adoptFd(fd);
                Looper.myQueue().addOnFileDescriptorEventListener(timer.getFileDescriptor(),
                    MessageQueue.OnFileDescriptorEventListener.EVENT_INPUT,
                    (file,events)->{mark("native_deadline");close();return 0;});
            }else
