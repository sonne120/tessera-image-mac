#pragma once
#include <atomic>
#include <vector>

template <typename T, size_t Capacity>
class SpscRingBuffer {
    static_assert((Capacity & (Capacity - 1)) == 0, "Capacity must be a power of 2");
public:
    SpscRingBuffer() : head_(0), cached_tail_(0), tail_(0), cached_head_(0) { buffer_.resize(Capacity); }

    bool push(const T& item) {
        const size_t current_tail = tail_.load(std::memory_order_relaxed);
        if ((current_tail - cached_head_) == Capacity) {
            cached_head_ = head_.load(std::memory_order_acquire);
            if ((current_tail - cached_head_) == Capacity) return false;
        }
        buffer_[current_tail & (Capacity - 1)] = item;
        tail_.store(current_tail + 1, std::memory_order_release);
        return true;
    }

    bool pop(T& value) {
        const size_t current_head = head_.load(std::memory_order_relaxed);
        if (current_head == cached_tail_) {
            cached_tail_ = tail_.load(std::memory_order_acquire);
            if (current_head == cached_tail_) return false;
        }
        value = std::move(buffer_[current_head & (Capacity - 1)]);
        head_.store(current_head + 1, std::memory_order_release);
        return true;
    }

private:
    std::vector<T> buffer_;
    alignas(64) std::atomic<size_t> head_;
    alignas(64) size_t cached_tail_;
    alignas(64) std::atomic<size_t> tail_;
    alignas(64) size_t cached_head_;
};
