'use server';

export type OrderLine = { productId: string; size: string; quantity: number; price: number };

// Places an order on the server. A real shop would charge the customer and
// store the order here; this sample only checks the input and makes an id.
export async function placeOrder(lines: OrderLine[]): Promise<{ orderId: string; total: number }> {
  if (lines.length === 0) throw new Error('The cart is empty');
  const total = lines.reduce((sum, line) => sum + line.price * line.quantity, 0);
  const orderId = `ord_${Date.now().toString(36)}`;
  return { orderId, total };
}
