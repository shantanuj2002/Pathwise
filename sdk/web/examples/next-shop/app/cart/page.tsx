'use client';

import { useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCart, type CartItem } from '@/lib/cart';
import { placeOrder } from '../actions';

export default function CartPage() {
  const cart = useCart();
  const router = useRouter();
  const [checkoutOpen, setCheckoutOpen] = useState(false);
  const [removing, setRemoving] = useState<CartItem | null>(null);
  const [placing, setPlacing] = useState(false);

  async function confirmOrder() {
    setPlacing(true);
    const lines = cart.items.map((item) => ({
      productId: item.product.id,
      size: item.size,
      quantity: item.quantity,
      price: item.product.price,
    }));
    await placeOrder(lines);
    cart.clear();
    setPlacing(false);
    setCheckoutOpen(false);
    router.push('/');
  }

  if (cart.items.length === 0) {
    return (
      <div>
        <p>Your cart is empty</p>
        <Link href="/">Continue shopping</Link>
      </div>
    );
  }

  return (
    <div>
      <h1>Cart</h1>
      <ul className="cart">
        {cart.items.map((item) => (
          <li key={`${item.product.id}-${item.size}`}>
            <Link href={`/products/${item.product.id}`}>{item.product.name}</Link>
            <span>
              Size {item.size} · ${(item.product.price * item.quantity).toFixed(2)}
            </span>
            <button aria-label="Decrease quantity" onClick={() => cart.changeQuantity(item, -1)}>
              −
            </button>
            <span>{item.quantity}</span>
            <button aria-label="Increase quantity" onClick={() => cart.changeQuantity(item, 1)}>
              +
            </button>
            <button onClick={() => setRemoving(item)}>Remove</button>
          </li>
        ))}
      </ul>

      <button className="primary" onClick={() => setCheckoutOpen(true)}>
        Checkout · ${cart.total.toFixed(2)}
      </button>

      {removing && (
        <div className="dialog">
          <p>Remove {removing.product.name}?</p>
          <button onClick={() => setRemoving(null)}>Keep</button>
          <button
            onClick={() => {
              cart.remove(removing);
              setRemoving(null);
            }}
          >
            Remove
          </button>
        </div>
      )}

      {checkoutOpen && (
        <div className="dialog">
          <p>
            Place order? {cart.count} items · ${cart.total.toFixed(2)}
          </p>
          <button className="primary" disabled={placing} onClick={confirmOrder}>
            Place order
          </button>
          <button onClick={() => setCheckoutOpen(false)}>Cancel</button>
        </div>
      )}
    </div>
  );
}
